import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/settings.dart';
import '../../services/vpn_channel.dart';
import '../../state/app_state.dart';
import '../../ui/format.dart';
import '../../ui/home_page.dart';
import '../../ui/theme.dart';
import 'simple_strings_fa.dart';

/// Connected accent colour, consistent with the main status card.
const _connectedGreen = Color(0xFF1FA463);

/// Minimal, modern Persian (RTL) home screen built on top of [AppState].
class SimpleHomePage extends StatefulWidget {
  const SimpleHomePage({super.key});

  @override
  State<SimpleHomePage> createState() => _SimpleHomePageState();
}

class _SimpleHomePageState extends State<SimpleHomePage>
    with SingleTickerProviderStateMixin {
  Timer? _durationTicker;
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _durationTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && AppScope.read(context).isConnected) {
        setState(() {});
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isBusy = AppScope.of(context).isBusy;
    if (isBusy && !_pulseController.isAnimating) {
      _pulseController.repeat();
    } else if (!isBusy && _pulseController.isAnimating) {
      _pulseController.stop();
      _pulseController.reset();
    }
  }

  @override
  void dispose() {
    _durationTicker?.cancel();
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
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const Directionality(
          textDirection: TextDirection.ltr,
          child: HomePage(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final failed =
        state.status == VpnStatus.disconnected && state.error != null;

    final (statusTitle, statusSubtitle) = switch (state.status) {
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
      VpnStatus.disconnected when failed => (
        SimpleStringsFa.statusFailed,
        SimpleStringsFa.tapToConnect,
      ),
      VpnStatus.disconnected => (
        SimpleStringsFa.statusDisconnected,
        SimpleStringsFa.tapToConnect,
      ),
    };

    final statusColor = state.isConnected
        ? _connectedGreen
        : (failed ? scheme.error : scheme.onSurface);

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
                  if (state.needsReconnect)
                    _ReconnectBanner(onApply: state.reconnect)
                  else
                    const SizedBox(height: 4),

                  // Center hero area: power button, status, duration and error box.
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ConnectButton(
                          status: state.status,
                          pulseAnimation: _pulseController,
                          onTap: state.toggle,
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
                        if (state.isConnected && state.connectedAt != null) ...[
                          const SizedBox(height: 14),
                          _DurationChip(
                            duration: DateTime.now().difference(
                              state.connectedAt!,
                            ),
                          ),
                        ],
                        if (failed && state.error != null) ...[
                          const SizedBox(height: 18),
                          _ErrorCard(rawError: state.error!),
                        ],
                      ],
                    ),
                  ),

                  // Bottom information card: active mode, ping and quick speed test.
                  _ConnectionInfoCard(state: state),
                ],
              ),
            ),
          ),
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
  final Animation<double> pulseAnimation;
  final VoidCallback onTap;

  const _ConnectButton({
    required this.status,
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
    final isConnected = widget.status == VpnStatus.connected;
    final isBusy =
        widget.status == VpnStatus.connecting ||
        widget.status == VpnStatus.disconnecting;

    final (Color fill, Color iconColor) = switch (widget.status) {
      VpnStatus.connected => (_connectedGreen, Colors.white),
      VpnStatus.disconnected => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      VpnStatus.connecting ||
      VpnStatus.disconnecting => (scheme.primary, scheme.onPrimary),
    };

    final semanticsLabel = switch (widget.status) {
      VpnStatus.disconnected => SimpleStringsFa.connectSemantics,
      VpnStatus.connected => SimpleStringsFa.disconnectSemantics,
      VpnStatus.connecting ||
      VpnStatus.disconnecting => SimpleStringsFa.cancelSemantics,
    };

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
                          Icons.power_settings_new_rounded,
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

  const _ConnectionInfoCard({required this.state});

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
              onPressed: state.isConnected && !state.pinging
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
