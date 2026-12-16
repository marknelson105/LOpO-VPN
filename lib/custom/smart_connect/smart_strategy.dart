import '../../services/cloudflare_api.dart';
import '../../services/xray/models.dart';
import '../../state/app_state.dart';

/// Describes a single connection strategy in the Smart Connect priority chain.
class SmartStrategy {
  final String id;
  final String titleFa;
  final ConnectionMode mode;
  final ConnectionVariant? variant;
  final MasqueVariant? masqueVariant;
  final ServerlessMode? serverlessMode;
  final Duration connectTimeout;

  const SmartStrategy({
    required this.id,
    required this.titleFa,
    required this.mode,
    this.variant,
    this.masqueVariant,
    this.serverlessMode,
    this.connectTimeout = const Duration(seconds: 12),
  });

  /// True for Cloudflare-backed routes that benefit from the IP/endpoint scanner.
  bool get isCloudflareRoute =>
      mode == ConnectionMode.worker ||
      mode == ConnectionMode.masque ||
      mode == ConnectionMode.warp;

  /// Applies this strategy's mode and sub-mode settings onto [state].
  void applyTo(AppState state) {
    state.setMode(mode);
    if (variant != null && mode.hasVariants) {
      state.setVariant(variant!);
    }
    if (masqueVariant != null && mode == ConnectionMode.masque) {
      state.setMasqueVariant(masqueVariant!);
    }
    if (serverlessMode != null && mode == ConnectionMode.serverless) {
      state.setServerlessMode(serverlessMode!);
    }
  }
}

/// Default Iran-optimized Smart Connect strategy chain and eligibility checks.
abstract final class SmartStrategies {
  static const workerFragmentId = 'worker_fragment';
  static const masqueObfuscatedId = 'masque_obfuscated';
  static const warpObfuscatedId = 'warp_obfuscated';
  static const serverlessDfId = 'serverless_df';
  static const psiphonId = 'psiphon';
  static const torId = 'tor';

  static const workerFragment = SmartStrategy(
    id: workerFragmentId,
    titleFa: 'کلودفلر (VLESS · فرگمنت)',
    mode: ConnectionMode.worker,
    variant: ConnectionVariant.fragment,
    connectTimeout: Duration(seconds: 12),
  );

  static const masqueObfuscated = SmartStrategy(
    id: masqueObfuscatedId,
    titleFa: 'ماسک (MASQUE · مبهم‌سازی)',
    mode: ConnectionMode.masque,
    masqueVariant: MasqueVariant.obfuscated,
    connectTimeout: Duration(seconds: 12),
  );

  static const warpObfuscated = SmartStrategy(
    id: warpObfuscatedId,
    titleFa: 'وارپ (WARP · مبهم‌سازی)',
    mode: ConnectionMode.warp,
    variant: ConnectionVariant.obfuscated,
    connectTimeout: Duration(seconds: 12),
  );

  static const serverlessDf = SmartStrategy(
    id: serverlessDfId,
    titleFa: 'بدون سرور (دامین فرانتینگ)',
    mode: ConnectionMode.serverless,
    serverlessMode: ServerlessMode.domainFronting,
    connectTimeout: Duration(seconds: 10),
  );

  static const psiphon = SmartStrategy(
    id: psiphonId,
    titleFa: 'سایفون (Psiphon)',
    mode: ConnectionMode.psiphon,
    connectTimeout: Duration(seconds: 18),
  );

  static const tor = SmartStrategy(
    id: torId,
    titleFa: 'تور (Tor)',
    mode: ConnectionMode.tor,
    connectTimeout: Duration(seconds: 25),
  );

  /// Full ordered priority chain before filtering by current [AppState] readiness.
  static const List<SmartStrategy> defaultChain = [
    workerFragment,
    masqueObfuscated,
    warpObfuscated,
    serverlessDf,
    psiphon,
    tor,
  ];

  /// Whether the selected Cloudflare Worker deployment is available and ready to connect.
  static bool isWorkerReady(AppState state) {
    if (!state.availableModes.contains(ConnectionMode.worker)) return false;
    final current = state.selected;
    if (current == null || state.worker == null || state.workerUuid == null) {
      return false;
    }
    if (current.deployment.version < CloudflareApi.minWorkerVersion) {
      return false;
    }
    if (state.isDeploying(current.account, current.deployment)) {
      return false;
    }
    return true;
  }

  /// Returns the subset of [defaultChain] currently supported and ready on [state].
  static List<SmartStrategy> eligibleFor(AppState state) {
    final available = state.availableModes;
    return [
      for (final strategy in defaultChain)
        if (_isEligible(strategy, state, available)) strategy,
    ];
  }

  static bool _isEligible(
    SmartStrategy strategy,
    AppState state,
    List<ConnectionMode> available,
  ) {
    if (!available.contains(strategy.mode)) return false;
    if (strategy.mode == ConnectionMode.worker) {
      return isWorkerReady(state);
    }
    return true;
  }
}
