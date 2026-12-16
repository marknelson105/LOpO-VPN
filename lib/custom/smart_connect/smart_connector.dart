import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../services/scanner_channel.dart';
import '../../services/vpn_channel.dart';
import '../../services/xray/models.dart';
import '../../services/xray/xray_config_builder.dart';
import '../../state/app_state.dart';
import 'network_cache.dart';
import 'smart_strategy.dart';

/// Orchestrates multi-step Smart Connect with per-network strategy caching and
/// a single lightweight, on-demand Cloudflare IP/endpoint scan.
class SmartConnectController extends ChangeNotifier {
  static const _disconnectTimeout = Duration(seconds: 8);
  static const _scanHardTimeout = Duration(seconds: 18);
  static const _scanStopGrace = Duration(seconds: 2);
  static const _scannerReleaseSettle = Duration(milliseconds: 250);

  final NetworkCache _cache;

  SmartConnectController({NetworkCache cache = const NetworkCache()})
    : _cache = cache;

  bool _isRunning = false;
  bool _isScanning = false;
  String? _statusMessageFa;
  int _currentStep = 0;
  int _totalSteps = 0;
  String? _activeStrategyTitleFa;
  String? _lastFailureFa;
  String? _activeNetworkKey;

  int _runId = 0;
  bool _cancelled = false;
  bool _disposed = false;
  Completer<void>? _cancelSignal;
  StreamSubscription<ScannerEvent>? _scannerSub;

  bool get isRunning => _isRunning;
  bool get isScanning => _isScanning;
  String? get statusMessageFa => _statusMessageFa;
  int get currentStep => _currentStep;
  int get totalSteps => _totalSteps;
  String? get activeStrategyTitleFa => _activeStrategyTitleFa;
  String? get lastFailureFa => _lastFailureFa;
  String? get activeNetworkKey => _activeNetworkKey;

  bool _isStale(int runId) => _disposed || _cancelled || runId != _runId;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  /// Clears the previous failure banner (for example before a manual action).
  void clearFailure() {
    if (_lastFailureFa == null) return;
    _lastFailureFa = null;
    _safeNotify();
  }

  /// Runs the stepped Smart Connect sequence on [state].
  Future<void> start(AppState state) async {
    if (_isRunning || _disposed) return;

    final runId = ++_runId;
    _cancelled = false;
    _cancelSignal = Completer<void>();

    _isRunning = true;
    _isScanning = false;
    _currentStep = 0;
    _totalSteps = 0;
    _activeStrategyTitleFa = null;
    _lastFailureFa = null;
    _statusMessageFa = 'در حال بررسی شبکه فعلی…';
    _safeNotify();

    try {
      final networkKey = await _cache.detectNetworkKey();
      if (_isStale(runId)) return;
      _activeNetworkKey = networkKey;

      final eligible = SmartStrategies.eligibleFor(state);
      if (eligible.isEmpty) {
        _lastFailureFa = 'هیچ روش اتصال آماده‌ای پیدا نشد.';
        return;
      }

      // Build queue and promote the cached successful strategy for this network to priority 0.
      final queue = List<SmartStrategy>.of(eligible);
      final cachedId = await _cache.getLastStrategyId(networkKey);
      if (_isStale(runId)) return;

      if (cachedId != null) {
        final idx = queue.indexWhere((s) => s.id == cachedId);
        if (idx > 0) {
          final preferred = queue.removeAt(idx);
          queue.insert(0, preferred);
        }
      }

      final cloudflareIds = {
        for (final s in queue)
          if (s.isCloudflareRoute) s.id,
      };
      final triedCloudflareIds = <String>{};
      var scanAttempted = false;

      _totalSteps = queue.length;
      _safeNotify();

      for (var i = 0; i < queue.length; i++) {
        if (_isStale(runId)) return;
        final strategy = queue[i];
        _currentStep = i + 1;
        _activeStrategyTitleFa = strategy.titleFa;
        _safeNotify();

        final connected = await _tryStrategy(state, strategy, runId);
        if (_isStale(runId)) return;

        if (connected) {
          await _cache.saveLastStrategyId(networkKey, strategy.id);
          if (_isStale(runId)) return;
          _lastFailureFa = null;
          _statusMessageFa = 'متصل شد با ${strategy.titleFa}';
          return;
        }

        if (strategy.isCloudflareRoute) {
          triedCloudflareIds.add(strategy.id);
        }

        // On-demand lightweight scan: runs at most once, right after all eligible
        // Cloudflare routes fail and before falling back to Serverless/Psiphon/Tor.
        final allCloudflareFailed =
            cloudflareIds.isNotEmpty &&
            triedCloudflareIds.length == cloudflareIds.length;
        if (allCloudflareFailed && !scanAttempted && ScannerChannel.isSupported) {
          scanAttempted = true;
          final scanTarget = _pickScanTarget(state, queue);
          if (scanTarget != null) {
            final retryStrategy = scanTarget.strategy;
            final ips = await _runLightweightScan(
              state,
              isVless: scanTarget.isVless,
              runId: runId,
            );
            if (_isStale(runId)) return;

            if (ips.isNotEmpty) {
              state.installScannedIPs(
                ips,
                protocol: scanTarget.isVless ? 'vless' : 'warp',
                port: scanTarget.port,
              );
              _activeStrategyTitleFa = retryStrategy.titleFa;
              _statusMessageFa =
                  '${ips.length} آی‌پی سالم پیدا شد؛ تلاش مجدد با ${retryStrategy.titleFa}…';
              _safeNotify();

              final retryConnected = await _tryStrategy(
                state,
                retryStrategy,
                runId,
              );
              if (_isStale(runId)) return;

              if (retryConnected) {
                await _cache.saveLastStrategyId(networkKey, retryStrategy.id);
                if (_isStale(runId)) return;
                _lastFailureFa = null;
                _statusMessageFa = 'متصل شد با ${retryStrategy.titleFa}';
                return;
              }
            }
          }
        }
      }

      if (!_isStale(runId)) {
        await _ensureDisconnected(state, runId);
        _lastFailureFa =
            'هیچ‌کدام از مسیرهای اتصال پاسخ ندادند. اینترنت خود را بررسی کنید یا از حالت پیشرفته تنظیمات را چک کنید.';
      }
    } on _PermissionDeniedAbort {
      if (!_isStale(runId)) {
        _lastFailureFa =
            'دسترسی VPN تأیید نشد. لطفاً هنگام درخواست سیستم، مجوز اتصال VPN را قبول کنید.';
      }
    } catch (_) {
      if (!_isStale(runId)) {
        await _ensureDisconnected(state, runId);
        _lastFailureFa =
            'در فرآیند اتصال هوشمند خطایی رخ داد. دوباره تلاش کنید.';
      }
    } finally {
      if (runId == _runId) {
        _isRunning = false;
        _isScanning = false;
        _statusMessageFa = null;
        _activeStrategyTitleFa = null;
        _currentStep = 0;
        _totalSteps = 0;
        _safeNotify();
      }
    }
  }

  /// Immediately cancels the active Smart Connect run, stops any running scanner,
  /// and disconnects the VPN if it is connecting or connected.
  Future<void> cancel(AppState state) async {
    _runId++;
    _cancelled = true;
    final signal = _cancelSignal;
    if (signal != null && !signal.isCompleted) {
      signal.complete();
    }

    final hadScanner = _isScanning || _scannerSub != null;
    _isRunning = false;
    _isScanning = false;
    _statusMessageFa = null;
    _activeStrategyTitleFa = null;
    _currentStep = 0;
    _totalSteps = 0;
    _safeNotify();

    if (hadScanner) {
      await _safeStopScanner();
      await _scannerSub?.cancel();
      _scannerSub = null;
    }

    if (state.status == VpnStatus.connected ||
        state.status == VpnStatus.connecting) {
      try {
        await state.disconnect();
      } catch (_) {
        // Ignore disconnect errors on cancellation.
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _runId++;
    _cancelled = true;
    final signal = _cancelSignal;
    if (signal != null && !signal.isCompleted) {
      signal.complete();
    }
    if (_isScanning || _scannerSub != null) {
      unawaited(_safeStopScanner());
      unawaited(_scannerSub?.cancel());
      _scannerSub = null;
    }
    super.dispose();
  }

  ({bool isVless, int port, SmartStrategy strategy})? _pickScanTarget(
    AppState state,
    List<SmartStrategy> queue,
  ) {
    final hasWorker =
        SmartStrategies.isWorkerReady(state) &&
        queue.any((s) => s.id == SmartStrategies.workerFragmentId);
    if (hasWorker) {
      return (
        isVless: true,
        port: 443,
        strategy: SmartStrategies.workerFragment,
      );
    }
    final hasWarp =
        state.profile.warp.account != null &&
        queue.any((s) => s.id == SmartStrategies.warpObfuscatedId);
    if (hasWarp) {
      return (
        isVless: false,
        port: 2408,
        strategy: SmartStrategies.warpObfuscated,
      );
    }
    return null;
  }

  Future<bool> _tryStrategy(
    AppState state,
    SmartStrategy strategy,
    int runId,
  ) async {
    if (_isStale(runId)) return false;

    // Skip Domain Fronting cleanly when the MITM CA has not been installed yet.
    if (strategy.mode == ConnectionMode.serverless &&
        strategy.serverlessMode == ServerlessMode.domainFronting) {
      final hasCa = await state.hasMitmCa();
      if (_isStale(runId) || !hasCa) return false;
    }

    final ready = await _ensureDisconnected(state, runId);
    if (!ready || _isStale(runId)) return false;

    strategy.applyTo(state);
    _activeStrategyTitleFa = strategy.titleFa;
    _statusMessageFa = 'تلاش با ${strategy.titleFa}…';
    _safeNotify();

    final reachedConnected = await _connectAndAwait(
      state,
      timeout: strategy.connectTimeout,
      runId: runId,
    );
    if (_isStale(runId)) return false;

    if (!reachedConnected) {
      final err = state.error?.toLowerCase() ?? '';
      if (err.contains('vpn permission')) {
        throw const _PermissionDeniedAbort();
      }
      await _ensureDisconnected(state, runId);
      return false;
    }

    // Verify real tunnel reachability via testPing().
    _statusMessageFa = 'بررسی سرعت ${strategy.titleFa}…';
    _safeNotify();
    await state.testPing();
    if (_isStale(runId)) return false;

    final ping = state.pingMs;
    if (state.isConnected && ping != null && ping > 0) {
      return true;
    }

    _statusMessageFa = 'پاسخ پینگ ${strategy.titleFa} ناموفق بود؛ تغییر مسیر…';
    _safeNotify();
    await _ensureDisconnected(state, runId);
    return false;
  }

  Future<bool> _ensureDisconnected(AppState state, int runId) async {
    if (_isStale(runId)) return false;
    if (state.status == VpnStatus.disconnected) return true;

    try {
      await state.disconnect();
    } catch (_) {
      // Fall through to listener wait in case disconnect is already in progress.
    }
    if (_isStale(runId)) return false;
    if (state.status == VpnStatus.disconnected) return true;

    final completer = Completer<bool>();
    late final VoidCallback listener;
    Timer? timer;

    void finish(bool value) {
      if (completer.isCompleted) return;
      timer?.cancel();
      state.removeListener(listener);
      completer.complete(value);
    }

    listener = () {
      if (_isStale(runId)) {
        finish(false);
      } else if (state.status == VpnStatus.disconnected) {
        finish(true);
      }
    };

    state.addListener(listener);
    timer = Timer(_disconnectTimeout, () {
      finish(state.status == VpnStatus.disconnected);
    });
    _cancelSignal?.future.then((_) => finish(false));

    // Re-check once after attaching in case state changed synchronously.
    if (state.status == VpnStatus.disconnected) {
      finish(true);
    }
    return completer.future;
  }

  Future<bool> _connectAndAwait(
    AppState state, {
    required Duration timeout,
    required int runId,
  }) async {
    if (_isStale(runId)) return false;

    final completer = Completer<bool>();
    late final VoidCallback listener;
    Timer? timer;
    var sawConnecting = false;

    void finish(bool value) {
      if (completer.isCompleted) return;
      timer?.cancel();
      state.removeListener(listener);
      completer.complete(value);
    }

    listener = () {
      if (_isStale(runId)) {
        finish(false);
        return;
      }
      switch (state.status) {
        case VpnStatus.connected:
          finish(true);
        case VpnStatus.connecting:
          sawConnecting = true;
        case VpnStatus.disconnected:
          if (sawConnecting || state.error != null) {
            finish(false);
          }
        case VpnStatus.disconnecting:
          break;
      }
    };

    state.addListener(listener);
    timer = Timer(timeout, () => finish(state.isConnected));
    _cancelSignal?.future.then((_) => finish(false));

    final connectFuture = state.connect();
    unawaited(
      connectFuture.whenComplete(() {
        if (!completer.isCompleted && state.status == VpnStatus.disconnected) {
          finish(false);
        }
      }),
    );

    return completer.future;
  }

  Future<List<String>> _runLightweightScan(
    AppState state, {
    required bool isVless,
    required int runId,
  }) async {
    // Native CoreManager requires VPN to be completely DISCONNECTED before scanning.
    final disconnected = await _ensureDisconnected(state, runId);
    if (!disconnected || _isStale(runId)) return const [];

    _isScanning = true;
    _activeStrategyTitleFa = isVless ? 'اسکنر کلودفلر' : 'اسکنر وارپ';
    _statusMessageFa = isVless
        ? 'جستجوی سریع IP سالم کلودفلر…'
        : 'جستجوی سریع اندپوینت سالم WARP…';
    _safeNotify();

    Timer? hardTimer;
    Timer? stopGraceTimer;
    var scannerStarted = false;
    var stopRequested = false;

    try {
      final cidrs = await ScannerAssets.loadCidrs(warpLike: !isVless);
      if (_isStale(runId)) return const [];

      final protocol = isVless ? ScanProtocol.vless : ScanProtocol.warp;
      final mode = isVless ? 'fragment' : 'noise';
      final port = isVless ? 443 : 2408;
      final builder = state.builder;
      final sni = isVless
          ? builder.scannerDomain(masque: false)
          : 'engage.cloudflareclient.com';
      final outbound = builder.scannerOutbound(
        protocol: protocol.wireName,
        mode: mode,
        domain: sni,
        port: port,
      );
      final modeData = isVless
          ? <String, dynamic>{
              'fragments': state.profile.fragments
                  .map((item) => item.toJson())
                  .toList(),
            }
          : <String, dynamic>{
              'noises': state.profile.udpNoises
                  .map((item) => item.toJson())
                  .toList(),
              'noiseReset': state.profile.udpNoiseReset.toJson(),
            };

      final options = <String, dynamic>{
        'protocol': protocol.wireName,
        'mode': mode,
        'sni': sni,
        'port': port,
        'cidrs': cidrs,
        'enableIpv6': state.profile.general.enableIpv6,
        'probeCount': 24,
        'outputCount': 3,
        'attemptCount': 2,
        'attemptInterval': 30,
        'probeInterval': 120,
        'outbound': outbound,
        'probeUrl': XrayConfigBuilder.probeUrl,
        ...modeData,
      };

      await _scannerSub?.cancel();
      _scannerSub = null;

      final done = Completer<List<ScanResult>>();
      var collected = const <ScanResult>[];

      void requestStop() {
        if (stopRequested) return;
        stopRequested = true;
        unawaited(_safeStopScanner());
        stopGraceTimer ??= Timer(_scanStopGrace, () {
          if (!done.isCompleted) done.complete(collected);
        });
      }

      _scannerSub = ScannerChannel.events.listen(
        (event) {
          if (event.results.isNotEmpty) {
            collected = event.results;
          }
          if (_isStale(runId)) {
            requestStop();
            if (!done.isCompleted) done.complete(const []);
            return;
          }
          switch (event.type) {
            case 'progress':
              final completed = event.completed;
              final total = event.total;
              if (completed != null && total != null && total > 0) {
                _statusMessageFa =
                    'جستجوی سریع IP سالم ($completed از $total)…';
                _safeNotify();
              }
              if (collected.length >= 2) {
                requestStop();
              }
            case 'done':
            case 'stopped':
            case 'error':
              if (!done.isCompleted) done.complete(collected);
          }
        },
        onError: (_) {
          if (!done.isCompleted) done.complete(collected);
        },
        onDone: () {
          if (!done.isCompleted) done.complete(collected);
        },
      );

      hardTimer = Timer(_scanHardTimeout, requestStop);
      _cancelSignal?.future.then((_) {
        if (done.isCompleted) return;
        requestStop();
        done.complete(const []);
      });

      await ScannerChannel.start(options);
      scannerStarted = true;
      if (_isStale(runId)) {
        requestStop();
        return const [];
      }

      final results = await done.future;
      if (_isStale(runId) || results.isEmpty) return const [];

      final sorted = List<ScanResult>.of(results)
        ..sort((a, b) => a.httpMillis.compareTo(b.httpMillis));
      return sorted.map((r) => r.ip).toSet().take(3).toList();
    } catch (_) {
      return const [];
    } finally {
      hardTimer?.cancel();
      stopGraceTimer?.cancel();
      if (scannerStarted && !stopRequested) {
        await _safeStopScanner();
      }
      await _scannerSub?.cancel();
      _scannerSub = null;
      // Allow native CoreManager's 100ms scanner watcher thread to release the lock
      // before the next connect() call starts the VPN service.
      if (scannerStarted && !_disposed && !_cancelled) {
        await Future<void>.delayed(_scannerReleaseSettle);
      }
      _isScanning = false;
      _safeNotify();
    }
  }

  Future<void> _safeStopScanner() async {
    try {
      await ScannerChannel.stop();
    } catch (_) {
      // Scanner may already have stopped.
    }
  }
}

class _PermissionDeniedAbort implements Exception {
  const _PermissionDeniedAbort();
}
