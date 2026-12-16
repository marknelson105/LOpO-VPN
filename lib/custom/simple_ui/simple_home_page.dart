import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/settings.dart';
import '../../services/vpn_channel.dart';
import '../../state/app_state.dart';
import '../../ui/format.dart';
import '../../ui/home_page.dart';
import '../../ui/theme.dart';
import '../smart_connect/network_cache.dart';
import '../smart_connect/smart_connector.dart';
import '../smart_connect/smart_logger.dart';
import 'simple_strings_fa.dart';

/// Connected accent colour, consistent with the main status card.
const _connectedGreen = Color(0xFF1FA463);

/// Minimal, modern Persian (RTL) home screen powered by [SmartConnectController]
/// and [AppState].
class SimpleHomePage extends StatefulWidget {
  const SimpleHomePage({super.key});

  @override
  State<SimpleHomePage> createState() => _SimpleHomePageState();
}

class _SimpleHomePageState extends State<SimpleHomePage>
    with SingleTickerProviderStateMixin {
  Timer? _durationTicker;
  late final AnimationController _pulseController;
  late final SmartConnectController _smartController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _smartController = SmartConnectController()
      ..addListener(_onSmartStateChanged);
    _durationTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && AppScope.read(context).isConnected) {
        setState(() {});
      }
    });
  }

  void _onSmartStateChanged() {
    if (!mounted) return;
    _syncPulse(AppScope.read(context).isBusy || _smartController.isRunning);
    setState(() {});
  }

  void _syncPulse(bool active) {
    if (active && !_pulseController.isAnimating) {
      _pulseController.repeat();
    } else if (!active && _pulseController.isAnimating) {
      _pulseController.stop();
      _pulseController.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse(AppScope.of(context).isBusy || _smartController.isRunning);
  }

  @override
  void dispose() {
    _durationTicker?.cancel();
    _smartController.removeListener(_onSmartStateChanged);
    _smartController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  void _toggleTheme(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    AppScope.read(
      context,
    ).setThemeMode(isDark ? ThemeMode.light : ThemeMode.dark);
  }

  void _openAdvancedMode(BuildContext context) {
    if (_smartController.isRunning) {
      unawaited(_smartController.cancel(AppScope.read(context)));
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const Directionality(
          textDirection: TextDirection.ltr,
          child: HomePage(),
        ),
      ),
    );
  }

  void _openLogSheet(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: _SmartLogSheet(
          logger: _smartController.logger,
          messenger: messenger,
        ),
      ),
    );
  }

  void _onPrimaryButtonTap(AppState state) {
    if (_smartController.isRunning) {
      unawaited(_smartController.cancel(state));
      return;
    }
    if (state.status == VpnStatus.disconnected) {
      unawaited(_smartController.start(state));
      return;
    }
    _smartController.clearFailure();
    unawaited(state.disconnect());
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final smartRunning = _smartController.isRunning;
    final smartFailed =
        !smartRunning &&
        state.status == VpnStatus.disconnected &&
        _smartController.lastFailureFa != null;
    final rawFailed =
        !smartRunning &&
        !smartFailed &&
        state.status == VpnStatus.disconnected &&
        state.error != null;
    final anyFailed = smartFailed || rawFailed;

    final (statusTitle, statusSubtitle) = smartRunning
        ? (
            _smartController.isScanning
                ? SimpleStringsFa.smartScanningTitle
                : SimpleStringsFa.smartConnectingTitle,
            _smartController.statusMessageFa ?? SimpleStringsFa.smartTapToStop,
          )
        : switch (state.status) {
            VpnStatus.connected => (
              SimpleStringsFa.statusConnected,
              state.exitDetail ?? SimpleStringsFa.tapToDisconnect,
            ),
            VpnStatus.connecting => (
              state.connectedAt == null
                  ? SimpleStringsFa.statusConnecting
                  : SimpleStringsFa.statusReconnecting,
              state.exitDetail ?? SimpleStringsFa.tapToCancel,
            ),
            VpnStatus.disconnecting => (
              SimpleStringsFa.statusDisconnecting,
              SimpleStringsFa.stoppingTunnel,
            ),
            VpnStatus.disconnected when smartFailed => (
              SimpleStringsFa.smartFailureTitle,
              SimpleStringsFa.smartTapToConnect,
            ),
            VpnStatus.disconnected when rawFailed => (
              SimpleStringsFa.statusFailed,
              SimpleStringsFa.smartTapToConnect,
            ),
            VpnStatus.disconnected => (
              SimpleStringsFa.statusDisconnected,
              SimpleStringsFa.smartTapToConnect,
            ),
          };

    final statusColor = !smartRunning && state.isConnected
        ? _connectedGreen
        : (anyFailed ? scheme.error : scheme.onSurface);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ImageIcon(
              const AssetImage('assets/icons/ic_stat_vpn.png'),
              size: 24,
              color: scheme.primary,
            ),
            const SizedBox(width: 8),
            const Text(
              SimpleStringsFa.appTitle,
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: SimpleStringsFa.connectionLogTitle,
            icon: const Icon(Icons.article_outlined),
            onPressed: () => _openLogSheet(context),
          ),
          IconButton(
            tooltip: isDark
                ? SimpleStringsFa.switchToLight
                : SimpleStringsFa.switchToDark,
            icon: Icon(
              isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
            ),
            onPressed: () => _toggleTheme(context),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: FilledButton.tonalIcon(
              onPressed: () => _openAdvancedMode(context),
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text(SimpleStringsFa.advancedMode),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight > 28
                    ? constraints.maxHeight - 28
                    : 0.0,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!smartRunning && state.needsReconnect)
                    _ReconnectBanner(onApply: state.reconnect)
                  else
                    const SizedBox(height: 4),

                  // Center hero area: power button, status, smart progress, duration and error box.
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ConnectButton(
                          status: state.status,
                          smartRunning: smartRunning,
                          isScanning: _smartController.isScanning,
                          pulseAnimation: _pulseController,
                          onTap: () => _onPrimaryButtonTap(state),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          statusTitle,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: statusColor,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          statusSubtitle,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (smartRunning) ...[
                          const SizedBox(height: 16),
                          _SmartProgressCard(controller: _smartController),
                        ],
                        if (!smartRunning &&
                            state.isConnected &&
                            state.connectedAt != null) ...[
                          const SizedBox(height: 14),
                          _DurationChip(
                            duration: DateTime.now().difference(
                              state.connectedAt!,
                            ),
                          ),
                        ],
                        if (smartFailed) ...[
                          const SizedBox(height: 18),
                          _SmartFailureCard(
                            message: _smartController.lastFailureFa!,
                          ),
                        ] else if (rawFailed && state.error != null) ...[
                          const SizedBox(height: 18),
                          _ErrorCard(rawError: state.error!),
                        ],
                      ],
                    ),
                  ),

                  // Bottom information card: active mode, ping and quick speed test.
                  _ConnectionInfoCard(state: state, smartRunning: smartRunning),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SmartProgressCard extends StatelessWidget {
  final SmartConnectController controller;

  const _SmartProgressCard({required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = controller.totalSteps;
    final current = controller.currentStep;
    final progressValue =
        !controller.isScanning && total > 0 && current > 0
            ? (current / total).clamp(0.0, 1.0)
            : null;
    final networkKey = controller.activeNetworkKey;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surfaceContainer,
      shape: roundedShape(
        kCardRadius,
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.75),
          width: 0.75,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  controller.isScanning
                      ? Icons.radar_rounded
                      : Icons.auto_awesome_rounded,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                if (total > 0 && current > 0)
                  Text(
                    SimpleStringsFa.smartStepProgress(current, total),
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                const Spacer(),
                if (networkKey != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      NetworkCache.labelFa(networkKey),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSecondaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progressValue,
                minHeight: 5,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              SimpleStringsFa.smartTapToStop,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmartFailureCard extends StatelessWidget {
  final String message;

  const _SmartFailureCard({required this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.errorContainer.withValues(alpha: 0.65),
      shape: roundedShape(
        kCardRadius,
        side: BorderSide(
          color: scheme.error.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: scheme.error,
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onErrorContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReconnectBanner extends StatelessWidget {
  final VoidCallback onApply;

  const _ReconnectBanner({required this.onApply});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surfaceContainer,
      shape: roundedShape(
        kCardRadius,
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.75),
          width: 0.75,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.sync_rounded, color: scheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                SimpleStringsFa.settingsChanged,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: onApply,
              child: const Text(SimpleStringsFa.applyReconnect),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectButton extends StatefulWidget {
  final VpnStatus status;
  final bool smartRunning;
  final bool isScanning;
  final Animation<double> pulseAnimation;
  final VoidCallback onTap;

  const _ConnectButton({
    required this.status,
    required this.smartRunning,
    required this.isScanning,
    required this.pulseAnimation,
    required this.onTap,
  });

  @override
  State<_ConnectButton> createState() => _ConnectButtonState();
}

class _ConnectButtonState extends State<_ConnectButton> {
  static const _buttonSize = 148.0;
  static const _outerSize = 188.0;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isBusy =
        widget.smartRunning ||
        widget.status == VpnStatus.connecting ||
        widget.status == VpnStatus.disconnecting;
    final isConnected = !widget.smartRunning && widget.status == VpnStatus.connected;

    final (Color fill, Color iconColor) = isBusy
        ? (scheme.primary, scheme.onPrimary)
        : isConnected
        ? (_connectedGreen, Colors.white)
        : (scheme.primaryContainer, scheme.onPrimaryContainer);

    final semanticsLabel = widget.smartRunning
        ? SimpleStringsFa.smartCancelSemantics
        : switch (widget.status) {
            VpnStatus.disconnected => SimpleStringsFa.smartConnectSemantics,
            VpnStatus.connected => SimpleStringsFa.disconnectSemantics,
            VpnStatus.connecting ||
            VpnStatus.disconnecting => SimpleStringsFa.cancelSemantics,
          };

    final iconData = widget.isScanning
        ? Icons.radar_rounded
        : Icons.power_settings_new_rounded;

    return Semantics(
      button: true,
      label: semanticsLabel,
      child: SizedBox(
        width: _outerSize,
        height: _outerSize,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (isBusy)
              AnimatedBuilder(
                animation: widget.pulseAnimation,
                builder: (context, _) {
                  final t = widget.pulseAnimation.value;
                  final size = _buttonSize + (40.0 * t);
                  final opacity = (1.0 - t) * 0.45;
                  return Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: fill.withValues(alpha: opacity),
                        width: 3,
                      ),
                    ),
                  );
                },
              ),
            if (isBusy)
              SizedBox(
                width: _buttonSize + 18,
                height: _buttonSize + 18,
                child: CircularProgressIndicator(
                  strokeWidth: 3.5,
                  strokeCap: StrokeCap.round,
                  color: fill,
                ),
              ),
            AnimatedScale(
              scale: _pressed ? 0.93 : 1.0,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                width: _buttonSize,
                height: _buttonSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color.lerp(fill, Colors.white, 0.16)!, fill],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: fill.withValues(alpha: isConnected ? 0.48 : 0.28),
                      blurRadius: isConnected ? 34 : 24,
                      offset: const Offset(0, 10),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.20),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Material(
                  type: MaterialType.transparency,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: widget.onTap,
                    onHighlightChanged: (v) => setState(() => _pressed = v),
                    child: Center(
                      child: AnimatedRotation(
                        turns: isConnected || isBusy ? 0.0 : 0.5,
                        duration: const Duration(milliseconds: 500),
                        curve: Curves.easeOutBack,
                        child: Icon(
                          iconData,
                          size: 62,
                          color: iconColor,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DurationChip extends StatelessWidget {
  final Duration duration;

  const _DurationChip({required this.duration});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.timer_outlined,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(
            SimpleStringsFa.durationLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              formatDuration(duration),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  final String rawError;

  const _ErrorCard({required this.rawError});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final translated = SimpleStringsFa.translateError(rawError);

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.errorContainer.withValues(alpha: 0.65),
      shape: roundedShape(
        kCardRadius,
        side: BorderSide(
          color: scheme.error.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: scheme.error,
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    translated.friendly,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (translated.technical.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      SimpleStringsFa.technicalErrorLabel,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onErrorContainer.withValues(alpha: 0.75),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        translated.technical,
                        textAlign: TextAlign.left,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: scheme.onErrorContainer.withValues(alpha: 0.8),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionInfoCard extends StatelessWidget {
  final AppState state;
  final bool smartRunning;

  const _ConnectionInfoCard({
    required this.state,
    required this.smartRunning,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ping = state.pingMs;

    final String pingText;
    final Color pingColor;
    if (!state.isConnected) {
      pingText = SimpleStringsFa.pingUnknown;
      pingColor = scheme.onSurfaceVariant;
    } else if (state.pinging) {
      pingText = SimpleStringsFa.pingTesting;
      pingColor = scheme.primary;
    } else if (ping == null) {
      pingText = SimpleStringsFa.pingUnknown;
      pingColor = scheme.onSurfaceVariant;
    } else if (ping < 0) {
      pingText = SimpleStringsFa.pingTimeout;
      pingColor = scheme.error;
    } else {
      pingText = SimpleStringsFa.pingMillis(ping);
      pingColor = ping <= 450 ? _connectedGreen : scheme.primary;
    }

    final appModeText = state.device.appMode == AppMode.proxy
        ? SimpleStringsFa.appModeProxy
        : SimpleStringsFa.appModeVpn;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surfaceContainer,
      shape: roundedShape(
        kHeroRadius,
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.75),
          width: 0.75,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  SimpleStringsFa.activeModeLabel,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    appModeText,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              SimpleStringsFa.activeConnectionSummary(state),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
            Row(
              children: [
                Icon(
                  Icons.speed_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  SimpleStringsFa.pingLabel,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                Text(
                  pingText,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: pingColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: !smartRunning && state.isConnected && !state.pinging
                  ? state.testPing
                  : null,
              icon: state.pinging
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: scheme.primary,
                      ),
                    )
                  : const Icon(Icons.bolt_rounded, size: 20),
              label: Text(
                state.pinging
                    ? SimpleStringsFa.pingTesting
                    : SimpleStringsFa.testSpeedButton,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmartLogSheet extends StatelessWidget {
  final SmartLogger logger;
  final ScaffoldMessengerState messenger;

  const _SmartLogSheet({
    required this.logger,
    required this.messenger,
  });

  Future<void> _copyReport() async {
    await Clipboard.setData(ClipboardData(text: logger.exportText()));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(SimpleStringsFa.logCopiedSnack),
          duration: Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return FractionallySizedBox(
      heightFactor: 0.72,
      child: ListenableBuilder(
        listenable: logger,
        builder: (context, _) {
          final entries = logger.entries;
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.article_outlined,
                      size: 22,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      SimpleStringsFa.connectionLogTitle,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        SimpleStringsFa.logLinesCount(entries.length),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(kCardRadius),
                      border: Border.all(
                        color: scheme.outlineVariant.withValues(alpha: 0.75),
                        width: 0.75,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: entries.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                SimpleStringsFa.connectionLogEmpty,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          )
                        : Directionality(
                            textDirection: TextDirection.ltr,
                            child: ListView.separated(
                              padding: const EdgeInsets.all(12),
                              itemCount: entries.length,
                              separatorBuilder: (_, _) => Divider(
                                height: 10,
                                color: scheme.outlineVariant.withValues(
                                  alpha: 0.35,
                                ),
                              ),
                              itemBuilder: (context, index) => _SmartLogRow(
                                entry: entries[index],
                              ),
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: entries.isEmpty ? null : _copyReport,
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text(SimpleStringsFa.copyLogButton),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: entries.isEmpty ? null : logger.clear,
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text(SimpleStringsFa.clearLogButton),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SmartLogRow extends StatelessWidget {
  final SmartLogEntry entry;

  const _SmartLogRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final levelColor = switch (entry.level) {
      SmartLogLevel.ok => _connectedGreen,
      SmartLogLevel.warn => const Color(0xFFD97706),
      SmartLogLevel.err => scheme.error,
      SmartLogLevel.info => scheme.primary,
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          entry.formattedTime,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: 'monospace',
            fontSize: 11,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: levelColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            entry.level.tag,
            style: theme.textTheme.labelSmall?.copyWith(
              fontFamily: 'monospace',
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: levelColor,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            entry.message,
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: 'monospace',
              fontSize: 11.5,
              height: 1.35,
              color: scheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}
