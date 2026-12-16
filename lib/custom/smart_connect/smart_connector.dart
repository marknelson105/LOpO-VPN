import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../services/scanner_channel.dart';
import '../../services/vpn_channel.dart';
import '../../services/xray/models.dart';
import '../../services/xray/xray_config_builder.dart';
import '../../state/app_state.dart';
import 'network_cache.dart';
import 'smart_logger.dart';
import 'smart_strategy.dart';

/// Orchestrates multi-step Smart Connect with per-network strategy caching,
/// diagnostic logging, and on-demand lightweight Cloudflare scans.
class SmartConnectController extends ChangeNotifier {
  static const _disconnectTimeout = Duration(seconds: 8);
  static const _vlessScanTimeout = Duration(seconds: 18);
  static const _warpMasqueScanTimeout = Duration(seconds: 15);
  static const _scanStopGrace = Duration(seconds: 2);
  static const _scannerReleaseSettle = Duration(milliseconds: 250);

  final NetworkCache cache;
  final SmartLogger logger;
  final bool _ownsLogger;

  SmartConnectController({
    this.cache = const NetworkCache(),
    SmartLogger? logger,
  }) : _ownsLogger = logger == null,
       logger = logger ?? SmartLogger();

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

    final totalWatch = Stopwatch()..start();

    try {
      final networkKey = await cache.detectNetworkKey();
      if (_isStale(runId)) return;
      _activeNetworkKey = networkKey;
      logger.info('Smart Connect started (network=$networkKey)');

      final eligible = SmartStrategies.eligibleFor(state);
      if (eligible.isEmpty) {
        logger.err('No eligible strategies available for current AppState');
        _lastFailureFa = 'هیچ روش اتصال آماده‌ای پیدا نشد.';
        return;
      }

      // Build queue and promote the cached successful strategy for this network to priority 0.
      final queue = List<SmartStrategy>.of(eligible);
      final cachedId = await cache.getLastStrategyId(networkKey);
      if (_isStale(runId)) return;

      if (cachedId != null) {
        final idx = queue.indexWhere((s) => s.id == cachedId);
        if (idx >= 0) {
          if (idx > 0) {
            final preferred = queue.removeAt(idx);
            queue.insert(0, preferred);
          }
          logger.info(
            'Cache hit ($networkKey): promoted $cachedId to priority 0',
          );
        } else {
          logger.info(
            'Cache entry $cachedId ($networkKey) skipped (not eligible)',
          );
        }
      } else {
        logger.info('Cache miss ($networkKey): using default priority chain');
      }

      logger.info(
        'Queue (${queue.length}): ${queue.map((s) => s.id).join(' -> ')}',
      );

      final workerIds = {
        for (final s in queue)
          if (s.isWorkerRoute) s.id,
      };
      final warpMasqueIds = {
        for (final s in queue)
          if (s.isWarpOrMasqueRoute) s.id,
      };
      final triedWorkerIds = <String>{};
      final triedWarpMasqueIds = <String>{};
      var vlessScanAttempted = false;
      var warpMasqueScanAttempted = false;

      _totalSteps = queue.length;
      _safeNotify();

      for (var i = 0; i < queue.length; i++) {
        if (_isStale(runId)) return;
        final strategy = queue[i];
        _currentStep = i + 1;
        _activeStrategyTitleFa = strategy.titleFa;
        _safeNotify();

        logger.info(
          'Step ${i + 1}/${queue.length}: ${strategy.id} (timeout=${strategy.connectTimeout.inSeconds}s)',
        );

        final connected = await _tryStrategy(state, strategy, runId);
        if (_isStale(runId)) return;

        if (connected) {
          await cache.saveLastStrategyId(networkKey, strategy.id);
          if (_isStale(runId)) return;
          _lastFailureFa = null;
          _statusMessageFa = 'متصل شد با ${strategy.titleFa}';
          logger.ok(
            'Connected via ${strategy.id} (ping=${state.pingMs}ms, total=${_formatElapsed(totalWatch.elapsed)}, cached=$networkKey)',
          );
          return;
        }

        if (strategy.isWorkerRoute) {
          triedWorkerIds.add(strategy.id);
        }
        if (strategy.isWarpOrMasqueRoute) {
          triedWarpMasqueIds.add(strategy.id);
        }

        // Stage 1 on-demand scan: once all eligible Worker strategies fail,
        // scan VLESS IPs, prioritize them at the front of vless.cleanIps, and
        // retry both worker_fragment and worker_normal.
        final allWorkerFailed =
            workerIds.isNotEmpty && triedWorkerIds.length == workerIds.length;
        if (allWorkerFailed &&
            !vlessScanAttempted &&
            ScannerChannel.isSupported &&
            SmartStrategies.isWorkerReady(state)) {
          vlessScanAttempted = true;
          final ips = await _runLightweightScan(
            state,
            protocol: ScanProtocol.vless,
            mode: 'fragment',
            port: 443,
            timeout: _vlessScanTimeout,
            runId: runId,
          );
          if (_isStale(runId)) return;

          if (ips.isNotEmpty) {
            final added = _installScannedIPsWithPriority(
              state,
              ips,
              protocol: 'vless',
              port: 443,
            );
            logger.info(
              'Prioritized ${ips.length} scanned IP(s) ($added new) at front of vless.cleanIps',
            );

            for (final retryStrategy in const [
              SmartStrategies.workerFragment,
              SmartStrategies.workerNormal,
            ]) {
              if (_isStale(runId)) return;
              _activeStrategyTitleFa = retryStrategy.titleFa;
              _statusMessageFa =
                  '${ips.length} آی‌پی سالم پیدا شد؛ تلاش مجدد با ${retryStrategy.titleFa}…';
              _safeNotify();
              logger.info(
                'Post-scan retry: ${retryStrategy.id} with prioritized clean IPs',
              );

              final retryConnected = await _tryStrategy(
                state,
                retryStrategy,
                runId,
              );
              if (_isStale(runId)) return;

              if (retryConnected) {
                await cache.saveLastStrategyId(networkKey, retryStrategy.id);
                if (_isStale(runId)) return;
                _lastFailureFa = null;
                _statusMessageFa = 'متصل شد با ${retryStrategy.titleFa}';
                logger.ok(
                  'Connected after VLESS scan via ${retryStrategy.id} (ping=${state.pingMs}ms, total=${_formatElapsed(totalWatch.elapsed)}, cached=$networkKey)',
                );
                return;
              }
            }
          }
        }

        // Stage 2 on-demand scan: once all eligible WARP/MASQUE strategies fail,
        // run a separate lightweight scan (15s, outputCount=3) for WARP or MASQUE,
        // prioritize fresh endpoints at the front, and retry the scanned route.
        final allWarpMasqueFailed =
            warpMasqueIds.isNotEmpty &&
            triedWarpMasqueIds.length == warpMasqueIds.length;
        if (allWarpMasqueFailed &&
            !warpMasqueScanAttempted &&
            ScannerChannel.isSupported) {
          warpMasqueScanAttempted = true;
          final target = _pickWarpOrMasqueScanTarget(state, queue);
          if (target != null) {
            final ips = await _runLightweightScan(
              state,
              protocol: target.protocol,
              mode: target.scanMode,
              port: target.port,
              timeout: _warpMasqueScanTimeout,
              runId: runId,
            );
            if (_isStale(runId)) return;

            if (ips.isNotEmpty) {
              final added = _installScannedIPsWithPriority(
                state,
                ips,
                protocol: target.installProtocol,
                port: target.port,
              );
              logger.info(
                'Prioritized ${ips.length} scanned endpoint(s) ($added new) at front of ${target.installProtocol}.endpoints',
              );

              final retryStrategy = target.retryStrategy;
              _activeStrategyTitleFa = retryStrategy.titleFa;
              _statusMessageFa =
                  '${ips.length} اندپوینت سالم پیدا شد؛ تلاش مجدد با ${retryStrategy.titleFa}…';
              _safeNotify();
              logger.info(
                'Post-scan retry: ${retryStrategy.id} with prioritized endpoints',
              );

              final retryConnected = await _tryStrategy(
                state,
                retryStrategy,
                runId,
              );
              if (_isStale(runId)) return;

              if (retryConnected) {
                await cache.saveLastStrategyId(networkKey, retryStrategy.id);
                if (_isStale(runId)) return;
                _lastFailureFa = null;
                _statusMessageFa = 'متصل شد با ${retryStrategy.titleFa}';
                logger.ok(
                  'Connected after ${target.protocol.wireName} scan via ${retryStrategy.id} (ping=${state.pingMs}ms, total=${_formatElapsed(totalWatch.elapsed)}, cached=$networkKey)',
                );
                return;
              }
            }
          }
        }
      }

      if (!_isStale(runId)) {
        await _ensureDisconnected(state, runId);
        logger.err(
          'All ${queue.length} strategies failed on $networkKey (total=${_formatElapsed(totalWatch.elapsed)})',
        );
        _lastFailureFa =
            'هیچ‌کدام از مسیرهای اتصال پاسخ ندادند. اینترنت خود را بررسی کنید یا از حالت پیشرفته تنظیمات را چک کنید.';
      }
    } on _PermissionDeniedAbort {
      if (!_isStale(runId)) {
        logger.err('Aborted: VPN permission denied by user');
        _lastFailureFa =
            'دسترسی VPN تأیید نشد. لطفاً هنگام درخواست سیستم، مجوز اتصال VPN را قبول کنید.';
      }
    } catch (error) {
      if (!_isStale(runId)) {
        logger.err('Smart Connect unexpected error: $error');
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
    final wasActive = _isRunning || _isScanning;
    _runId++;
    _cancelled = true;
    final signal = _cancelSignal;
    if (signal != null && !signal.isCompleted) {
      signal.complete();
    }

    if (wasActive) {
      logger.warn('Smart Connect cancelled by user');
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
    if (_ownsLogger) {
      logger.dispose();
    }
    super.dispose();
  }

  /// Installs [ips] via [AppState.installScannedIPs] and promotes them to the
  /// front of the setting list so Xray's balancer fallback (`proxy-2` for VLESS,
  /// `proxy-1` for WARP/MASQUE) immediately uses the freshest low-latency IP.
  int _installScannedIPsWithPriority(
    AppState state,
    List<String> ips, {
    required String protocol,
    required int port,
  }) {
    final added = state.installScannedIPs(ips, protocol: protocol, port: port);
    final path = switch (protocol) {
      'vless' => 'vless.cleanIps',
      'warp' => 'warp.endpoints',
      'masque' => 'masque.endpoints',
      _ => null,
    };
    if (path == null) return added;

    final formattedFresh = <String>[];
    final seen = <String>{};
    for (final ip in ips) {
      final entry = protocol == 'vless'
          ? ip
          : (ip.contains(':') ? '[$ip]:$port' : '$ip:$port');
      if (seen.add(entry)) {
        formattedFresh.add(entry);
      }
    }
    if (formattedFresh.isEmpty) return added;

    final current = state.readList(path);
    final reordered = <String>[
      ...formattedFresh,
      for (final existing in current)
        if (!seen.contains(existing)) existing,
    ];
    state.write(path, reordered);
    return added;
  }

  ({
    ScanProtocol protocol,
    String scanMode,
    String installProtocol,
    int port,
    SmartStrategy retryStrategy,
  })?
  _pickWarpOrMasqueScanTarget(AppState state, List<SmartStrategy> queue) {
    final hasWarp =
        state.profile.warp.account != null &&
        queue.any((s) => s.id == SmartStrategies.warpObfuscatedId);
    if (hasWarp) {
      return (
        protocol: ScanProtocol.warp,
        scanMode: 'noise',
        installProtocol: 'warp',
        port: 2408,
        retryStrategy: SmartStrategies.warpObfuscated,
      );
    }
    final hasMasque =
        state.profile.masque.account != null &&
        queue.any((s) => s.id == SmartStrategies.masqueObfuscatedId);
    if (hasMasque) {
      final isH3 = state.profile.masque.transport == 'h3';
      return (
        protocol: isH3 ? ScanProtocol.masqueH3 : ScanProtocol.masqueH2,
        scanMode: isH3 ? 'noise' : 'fragment',
        installProtocol: 'masque',
        port: 443,
        retryStrategy: SmartStrategies.masqueObfuscated,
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
      if (_isStale(runId)) return false;
      if (!hasCa) {
        logger.warn('Skipped ${strategy.id}: MITM CA not installed');
        return false;
      }
    }

    final ready = await _ensureDisconnected(state, runId);
    if (!ready || _isStale(runId)) return false;

    strategy.applyTo(state);
    _activeStrategyTitleFa = strategy.titleFa;
    _statusMessageFa = 'تلاش با ${strategy.titleFa}…';
    _safeNotify();

    final watch = Stopwatch()..start();
    final outcome = await _connectAndAwait(
      state,
      timeout: strategy.connectTimeout,
      runId: runId,
    );
    watch.stop();
    if (_isStale(runId)) return false;

    if (outcome != _ConnectOutcome.connected) {
      final err = state.error?.trim() ?? '';
      final detail = state.exitDetail?.trim() ?? '';
      final detailText = detail.isEmpty ? 'none' : detail;
      final statusName = state.status.name;
      final pingText = state.pingMs?.toString() ?? 'null';

      if (err.toLowerCase().contains('vpn permission')) {
        throw const _PermissionDeniedAbort();
      }
      if (outcome == _ConnectOutcome.timedOut) {
        logger.warn(
          '${strategy.id} timed out after ${_formatElapsed(watch.elapsed)} '
          '(status=$statusName, detail=$detailText, pingMs=$pingText, error=${err.isEmpty ? 'none' : err})',
        );
      } else if (err.isNotEmpty) {
        logger.err(
          '${strategy.id} failed in ${_formatElapsed(watch.elapsed)} '
          '(status=$statusName, pingMs=$pingText): $err',
        );
      } else {
        logger.warn(
          '${strategy.id} disconnected in ${_formatElapsed(watch.elapsed)} '
          '(status=$statusName, detail=$detailText, pingMs=$pingText, error=none)',
        );
      }
      await _ensureDisconnected(state, runId);
      return false;
    }

    // Verify real tunnel reachability via testPing().
    logger.info(
      '${strategy.id} tunnel up in ${_formatElapsed(watch.elapsed)}; running testPing()',
    );
    _statusMessageFa = 'بررسی سرعت ${strategy.titleFa}…';
    _safeNotify();

    final pingWatch = Stopwatch()..start();
    await state.testPing();
    pingWatch.stop();
    if (_isStale(runId)) return false;

    final ping = state.pingMs;
    if (state.isConnected && ping != null && ping > 0) {
      logger.ok(
        '${strategy.id} testPing OK: ${ping}ms (checked in ${_formatElapsed(pingWatch.elapsed)})',
      );
      return true;
    }

    logger.warn(
      '${strategy.id} testPing failed (pingMs=${ping ?? 'null'}, status=${state.status.name}, error=${state.error ?? 'none'}); disconnecting',
    );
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

  Future<_ConnectOutcome> _connectAndAwait(
    AppState state, {
    required Duration timeout,
    required int runId,
  }) async {
    if (_isStale(runId)) return _ConnectOutcome.failed;

    final completer = Completer<_ConnectOutcome>();
    late final VoidCallback listener;
    Timer? timer;
    var sawConnecting = false;

    void finish(_ConnectOutcome outcome) {
      if (completer.isCompleted) return;
      timer?.cancel();
      state.removeListener(listener);
      completer.complete(outcome);
    }

    listener = () {
      if (_isStale(runId)) {
        finish(_ConnectOutcome.failed);
        return;
      }
      switch (state.status) {
        case VpnStatus.connected:
          finish(_ConnectOutcome.connected);
        case VpnStatus.connecting:
          sawConnecting = true;
        case VpnStatus.disconnected:
          if (sawConnecting || state.error != null) {
            finish(_ConnectOutcome.failed);
          }
        case VpnStatus.disconnecting:
          break;
      }
    };

    state.addListener(listener);
    timer = Timer(
      timeout,
      () => finish(
        state.isConnected ? _ConnectOutcome.connected : _ConnectOutcome.timedOut,
      ),
    );
    _cancelSignal?.future.then((_) => finish(_ConnectOutcome.failed));

    final connectFuture = state.connect();
    unawaited(
      connectFuture.whenComplete(() {
        if (completer.isCompleted) return;
        if (state.status == VpnStatus.connected) {
          finish(_ConnectOutcome.connected);
        } else if (state.status == VpnStatus.disconnected) {
          finish(_ConnectOutcome.failed);
        }
      }),
    );

    return completer.future;
  }

  Future<List<String>> _runLightweightScan(
    AppState state, {
    required ScanProtocol protocol,
    required String mode,
    required int port,
    required Duration timeout,
    required int runId,
  }) async {
    // Native CoreManager requires VPN to be completely DISCONNECTED before scanning.
    final disconnected = await _ensureDisconnected(state, runId);
    if (!disconnected || _isStale(runId)) return const [];

    final protoName = protocol.wireName;

    _isScanning = true;
    _activeStrategyTitleFa = switch (protocol) {
      ScanProtocol.vless => 'اسکنر کلودفلر',
      ScanProtocol.warp => 'اسکنر وارپ',
      ScanProtocol.masqueH2 || ScanProtocol.masqueH3 => 'اسکنر ماسک',
    };
    _statusMessageFa = switch (protocol) {
      ScanProtocol.vless => 'جستجوی سریع IP سالم کلودفلر…',
      ScanProtocol.warp => 'جستجوی سریع اندپوینت سالم WARP…',
      ScanProtocol.masqueH2 ||
      ScanProtocol.masqueH3 => 'جستجوی سریع اندپوینت سالم MASQUE…',
    };
    _safeNotify();

    logger.info(
      'Starting quick $protoName scan (mode=$mode, port=$port, probes=24, output=3, timeout=${timeout.inSeconds}s)',
    );

    final scanWatch = Stopwatch()..start();
    Timer? hardTimer;
    Timer? stopGraceTimer;
    var scannerStarted = false;
    var stopRequested = false;

    try {
      final cidrs = await ScannerAssets.loadCidrs(
        warpLike: protocol.isWarpLike,
      );
      if (_isStale(runId)) return const [];

      final builder = state.builder;
      final sni = protocol == ScanProtocol.warp
          ? 'engage.cloudflareclient.com'
          : builder.scannerDomain(masque: protocol.isMasque);
      final outbound = builder.scannerOutbound(
        protocol: protoName,
        mode: mode,
        domain: sni,
        port: port,
      );
      final masque = state.profile.masque;
      final modeData = switch (protocol) {
        ScanProtocol.vless => <String, dynamic>{
          'fragments': state.profile.fragments
              .map((item) => item.toJson())
              .toList(),
        },
        ScanProtocol.warp => <String, dynamic>{
          'noises': state.profile.udpNoises
              .map((item) => item.toJson())
              .toList(),
          'noiseReset': state.profile.udpNoiseReset.toJson(),
        },
        ScanProtocol.masqueH3 => <String, dynamic>{
          'noises': masque.udpNoises.map((item) => item.toJson()).toList(),
          'noiseReset': masque.udpNoiseReset.toJson(),
        },
        ScanProtocol.masqueH2 => <String, dynamic>{
          'fragments': masque.fragments.map((item) => item.toJson()).toList(),
        },
      };

      final options = <String, dynamic>{
        'protocol': protoName,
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
              if (!done.isCompleted) done.complete(collected);
            case 'error':
              if (event.message != null && event.message!.isNotEmpty) {
                logger.warn('Scanner reported error: ${event.message}');
              }
              if (!done.isCompleted) done.complete(collected);
          }
        },
        onError: (Object error) {
          logger.warn('Scanner stream error: $error');
          if (!done.isCompleted) done.complete(collected);
        },
        onDone: () {
          if (!done.isCompleted) done.complete(collected);
        },
      );

      hardTimer = Timer(timeout, requestStop);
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
      scanWatch.stop();
      if (_isStale(runId)) return const [];

      if (results.isEmpty) {
        logger.warn(
          'Quick $protoName scan finished in ${_formatElapsed(scanWatch.elapsed)}: 0 IPs found',
        );
        return const [];
      }

      final sorted = List<ScanResult>.of(results)
        ..sort((a, b) => a.httpMillis.compareTo(b.httpMillis));
      final topIps = sorted.map((r) => r.ip).toSet().take(3).toList();
      final bestMs = sorted.first.httpMillis.round();
      logger.ok(
        'Quick $protoName scan finished in ${_formatElapsed(scanWatch.elapsed)}: found ${topIps.length} IP(s) (best ~${bestMs}ms)',
      );
      return topIps;
    } catch (error) {
      scanWatch.stop();
      if (!_isStale(runId)) {
        logger.err(
          'Quick $protoName scan failed after ${_formatElapsed(scanWatch.elapsed)}: $error',
        );
      }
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

  static String _formatElapsed(Duration duration) {
    final ms = duration.inMilliseconds;
    if (ms < 1000) return '${ms}ms';
    return '${(ms / 1000).toStringAsFixed(2)}s';
  }
}

enum _ConnectOutcome { connected, failed, timedOut }

class _PermissionDeniedAbort implements Exception {
  const _PermissionDeniedAbort();
}
