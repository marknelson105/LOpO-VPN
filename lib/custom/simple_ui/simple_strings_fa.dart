import '../../models/settings.dart';
import '../../services/xray/models.dart';
import '../../state/app_state.dart';

/// Persian (RTL) user-facing strings and helpers for the simple UI mode.
abstract final class SimpleStringsFa {
  // App bar
  static const appTitle = 'BPB VPN';
  static const advancedMode = 'حالت پیشرفته';
  static const switchToDark = 'حالت تیره';
  static const switchToLight = 'حالت روشن';

  // Connection statuses
  static const statusDisconnected = 'قطع است';
  static const statusConnecting = 'در حال اتصال…';
  static const statusReconnecting = 'در حال اتصال مجدد…';
  static const statusConnected = 'متصل است';
  static const statusDisconnecting = 'در حال قطع اتصال…';
  static const statusFailed = 'اتصال ناموفق بود';

  // Connection subtitles & semantics
  static const tapToConnect = 'برای اتصال لمس کنید';
  static const tapToDisconnect = 'برای قطع اتصال لمس کنید';
  static const tapToCancel = 'برای لغو اتصال لمس کنید';
  static const startingTunnel = 'در حال برقراری تونل امن…';
  static const stoppingTunnel = 'در حال بستن تونل…';
  static const connectSemantics = 'اتصال به VPN';
  static const disconnectSemantics = 'قطع اتصال VPN';
  static const cancelSemantics = 'لغو اتصال';

  // Reconnect banner
  static const settingsChanged =
      'تنظیمات تغییر کرده است. برای اعمال، دوباره متصل شوید.';
  static const applyReconnect = 'اعمال';

  // Info card & ping
  static const activeModeLabel = 'روش اتصال فعال';
  static const appModeVpn = 'حالت VPN';
  static const appModeProxy = 'حالت پروکسی';
  static const durationLabel = 'مدت اتصال';
  static const pingLabel = 'پینگ اتصال';
  static const pingUnknown = '—';
  static const pingTesting = 'در حال تست…';
  static const pingTimeout = 'بدون پاسخ';
  static const testSpeedButton = 'تست سرعت اتصال';
  static const technicalErrorLabel = 'جزئیات فنی:';

  // Smart Connect
  static const smartConnectingTitle = 'اتصال هوشمند…';
  static const smartScanningTitle = 'جستجوی IP سالم…';
  static const smartTapToConnect = 'برای اتصال هوشمند لمس کنید';
  static const smartTapToStop = 'برای توقف اتصال هوشمند لمس کنید';
  static const smartConnectSemantics = 'شروع اتصال هوشمند';
  static const smartCancelSemantics = 'توقف اتصال هوشمند';
  static const smartFailureTitle = 'اتصال هوشمند ناموفق بود';

  // Diagnostic log sheet
  static const connectionLogTitle = 'گزارش اتصال';
  static const connectionLogEmpty =
      'هنوز گزارشی ثبت نشده است. با شروع اتصال هوشمند، مراحل اینجا نمایش داده می‌شوند.';
  static const copyLogButton = 'کپی گزارش';
  static const clearLogButton = 'پاک کردن';
  static const logCopiedSnack = 'گزارش اتصال کپی شد';

  static String logLinesCount(int count) => '$count خط';

  static String smartStepProgress(int current, int total) =>
      'مرحله $current از $total';

  static String pingMillis(int ms) => '$ms میلی‌ثانیه';

  /// Readable Persian label for each [ConnectionMode].
  static String connectionModeLabel(ConnectionMode mode) => switch (mode) {
    ConnectionMode.worker => 'کلودفلر (VLESS)',
    ConnectionMode.warp => 'وارپ (WARP)',
    ConnectionMode.masque => 'ماسک (MASQUE)',
    ConnectionMode.psiphon => 'سایفون (Psiphon)',
    ConnectionMode.tor => 'تور (Tor)',
    ConnectionMode.serverless => 'بدون سرور (Serverless)',
    ConnectionMode.ssh => 'تونل SSH',
  };

  /// Readable Persian summary of the currently selected mode, sub-mode and exit node.
  static String activeConnectionSummary(AppState state) {
    final mode = state.mode;
    final parts = <String>[connectionModeLabel(mode)];

    final subMode = switch (mode) {
      ConnectionMode.worker => switch (state.variant) {
        ConnectionVariant.normal => 'معمولی',
        ConnectionVariant.fragment => 'فرگمنت',
        ConnectionVariant.browserDialer => 'مرورگر',
        ConnectionVariant.obfuscated => 'مبهم‌سازی‌شده',
      },
      ConnectionMode.warp => switch (state.variant) {
        ConnectionVariant.normal => 'معمولی',
        ConnectionVariant.obfuscated => 'مبهم‌سازی‌شده',
        ConnectionVariant.fragment => 'فرگمنت',
        ConnectionVariant.browserDialer => 'مرورگر',
      },
      ConnectionMode.masque => switch (state.masqueVariant) {
        MasqueVariant.normal => 'معمولی',
        MasqueVariant.obfuscated =>
          state.profile.masque.transport == 'h3' ? 'مبهم‌سازی‌شده' : 'فرگمنت',
      },
      ConnectionMode.serverless => switch (state.serverlessMode) {
        ServerlessMode.dns => 'فقط DNS',
        ServerlessMode.packet => 'پکت',
        ServerlessMode.domainFronting => 'دامین فرانتینگ',
      },
      ConnectionMode.tor => switch (state.device.torBridge) {
        'direct' => 'مستقیم',
        'custom' => 'پل سفارشی',
        final key => torBridges[key] ?? key,
      },
      ConnectionMode.psiphon || ConnectionMode.ssh => null,
    };
    if (subMode != null) parts.add(subMode);

    final isServerlessDns =
        mode == ConnectionMode.serverless &&
        state.serverlessMode == ServerlessMode.dns;
    if (mode != ConnectionMode.psiphon &&
        mode != ConnectionMode.tor &&
        !isServerlessDns) {
      final exitLabel = switch (state.exitNode) {
        ExitNode.worker => null,
        ExitNode.chain => 'پروکسی زنجیره‌ای',
        ExitNode.psiphon => 'خروج سایفون',
        ExitNode.tor => 'خروج تور',
      };
      if (exitLabel != null) parts.add(exitLabel);
    }

    return parts.join(' · ');
  }

  /// Converts common technical errors from [AppState.error] into simple Persian guidance,
  /// while preserving the original raw error text for troubleshooting.
  static ({String friendly, String technical}) translateError(String rawError) {
    final trimmed = rawError.trim();
    final lower = trimmed.toLowerCase();

    final String friendly;
    if (lower.contains('vpn permission')) {
      friendly =
          'دسترسی VPN تأیید نشد. لطفاً هنگام درخواست سیستم، مجوز اتصال VPN را قبول کنید.';
    } else if (lower.contains('stop the scanner')) {
      friendly =
          'اسکنر IP در حال اجرا است. ابتدا اسکنر را متوقف کنید و دوباره تلاش کنید.';
    } else if (lower.contains('mitm certificate')) {
      friendly =
          'برای حالت Domain Fronting ابتدا باید گواهی MITM را از تنظیمات حالت پیشرفته نصب کنید.';
    } else if (lower.contains('worker is updating')) {
      friendly =
          'ورکر کلودفلر در حال به‌روزرسانی است. چند لحظه صبر کنید و دوباره تلاش کنید.';
    } else if (lower.contains('update the worker') ||
        lower.contains('worker update failed')) {
      friendly =
          'ورکر کلودفلر نیاز به به‌روزرسانی دارد. از «حالت پیشرفته ← تنظیمات ← اکانت‌های کلودفلر» آن را آپدیت کنید.';
    } else if (lower.contains('host key changed') ||
        lower.contains("ssh server's key changed")) {
      friendly =
          'کلید امنیتی سرور SSH تغییر کرده است. یک بار دیگر روی دکمه اتصال بزنید تا کلید جدید تأیید شود.';
    } else if (lower.contains('no configuration found')) {
      friendly =
          'پیکربندی اتصال آماده نیست. لطفاً دوباره تلاش کنید یا تنظیمات اتصال را در حالت پیشرفته بررسی کنید.';
    } else if (lower.contains('timeout') || lower.contains('timed out')) {
      friendly =
          'پاسخی از سرور دریافت نشد (Timeout). وضعیت اینترنت خود را بررسی کنید یا روش اتصال دیگری امتحان کنید.';
    } else if (lower.contains('tor')) {
      friendly =
          'اتصال از طریق شبکه تور برقرار نشد. ممکن است پل انتخاب‌شده روی شبکه شما در دسترس نباشد.';
    } else if (lower.contains('psiphon')) {
      friendly =
          'اتصال از طریق سایفون برقرار نشد. لطفاً چند لحظه بعد دوباره تلاش کنید.';
    } else if (lower.contains('warp') || lower.contains('masque')) {
      friendly =
          'برقراری اتصال یا ثبت حساب کلودفلر انجام نشد. اتصال اینترنت را بررسی کنید و دوباره تلاش کنید.';
    } else if (lower.contains('socket') ||
        lower.contains('network') ||
        lower.contains('unreachable') ||
        lower.contains('connection refused') ||
        lower.contains('failed host lookup') ||
        lower.contains("can't reach")) {
      friendly =
          'ارتباط با سرور برقرار نشد. اتصال اینترنت خود را بررسی کنید یا از حالت پیشرفته روش دیگری انتخاب کنید.';
    } else {
      friendly =
          'در برقراری اتصال خطایی رخ داد. دوباره تلاش کنید یا روش اتصال را از حالت پیشرفته بررسی کنید.';
    }

    return (friendly: friendly, technical: trimmed);
  }
}
