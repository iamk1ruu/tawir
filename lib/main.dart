import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'starter_questions.dart';
import 'request_limiter.dart';
import 'splash_animation.dart';

const bool isDeveloperBuild = !bool.fromEnvironment('dart.vm.product');

const String kDefaultModelName = 'tawir';
const double kDefaultTemperature = 0.10;
const double kDefaultTopP = 0.85;
const double kDefaultMinP = 0.05;
const double kDefaultRepeatPenalty = 1.03;
const double kDefaultFrequencyPenalty = 0.3;
const int kDefaultMaxTokens = 1024;
const int kDefaultSeed = 42;
const int kMaxHistoryTurns = 16;

List<Map<String, String>> historyWindow(List<Map<String, String>> history, int limit) {
  if (history.length <= limit) return history;
  var start = history.length - limit;
  while (start < history.length - 1 && history[start]["role"] != "user") {
    start++;
  }
  return history.sublist(start);
}

/// Wall-clock time in Lingayen: Philippine Standard Time (UTC+8, no daylight
/// saving), whatever time zone the device is set to.
DateTime lingayenNow() => DateTime.now().toUtc().add(const Duration(hours: 8));

/// The backend's address, given at build time:
///   `flutter build web --dart-define=TAWIR_SERVER_URL=https://<workspace>--tawir.modal.run`
/// The backend is backend/tawir_modal.py, deployed on Modal as the app tawir.
const String kDefaultServerUrl = String.fromEnvironment('TAWIR_SERVER_URL');

// First byte can take a while on a Modal cold start (model load).
const Duration kFirstByteTimeout = Duration(seconds: 180);
// Longest silence allowed between streamed events.
const Duration kStreamIdleTimeout = Duration(seconds: 150);

final Map<String, String> defaultConfig = {
  'serverUrl': kDefaultServerUrl,
  'model': kDefaultModelName,
};

/// The server root, whatever endpoint path the user pasted.
String resolveBaseUrl(String rawUrl) {
  var url = rawUrl.trim();
  if (!url.startsWith("http://") && !url.startsWith("https://")) {
    url = "https://$url";
  }
  while (url.endsWith("/")) {
    url = url.substring(0, url.length - 1);
  }
  for (final suffix in const [
    "/v1/chat/completions",
    "/chat/completions",
    "/v1/agent",
    "/v1",
  ]) {
    if (url.endsWith(suffix)) {
      url = url.substring(0, url.length - suffix.length);
      break;
    }
  }
  return url;
}

String resolveEndpoint(String rawUrl) => "${resolveBaseUrl(rawUrl)}/v1/chat/completions";

String resolveAgentEndpoint(String rawUrl) => "${resolveBaseUrl(rawUrl)}/v1/agent";

/// What one streamed (or fallback) reply produced.
class _AgentResult {
  String text = "";
  bool isError = false;
  bool sawDone = false;

  /// The assistant message being filled in as tokens arrive.
  Map<String, String>? bubble;
}

void main() {
  runApp(const TAWIRApp());
}

/* Hallmark Â· genre: atmospheric Â· theme: pangasinan-heritage-neural-loop
 * Pre-emit critique: P5 H5 E5 S5 R5 V5
 * Color Anchors: Pangasinan Gold (#E5A93C), Neural Teal (#2EC4B6), Obsidian Navy (#121324)
 */

final ValueNotifier<ThemeMode> appThemeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);

/* ==========================================================================
   TAWIR Design System — Pangasinan Heritage & Salt Tokens (§3.1)
   ========================================================================== */
class TawirTheme {
  // Brand Logo Gradient (used ONLY on the logo ring and hero accent)
  static const LinearGradient logoGradient = LinearGradient(
    colors: [
      Color(0xFF0A6FAE), // Sea Blue
      Color(0xFF0B6F66), // Neural Teal
      Color(0xFF10B981), // Emerald
    ],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient brandGradient = logoGradient;

  // Surfaces (§3.1)
  static const Color salt = Color(0xFFFAFAF7);       // Page background – "asin" (salt)
  static const Color surface = Color(0xFFFFFFFF);    // Cards, inputs
  static const Color surface2 = Color(0xFFF1F3F6);   // Hover / subtle fills
  static const Color border = Color(0xFFC9CEDA);     // Input & chip borders (≥3:1)

  // Typography Tokens (§3.1)
  static const Color ink = Color(0xFF14142B);        // Primary text (≈16:1 on salt)
  static const Color inkMuted = Color(0xFF545A70);   // Secondary text (≈6.5:1 on salt)

  // Brand Palette (§3.1)
  static const Color navy = Color(0xFF1B1A3F);       // Primary buttons, logo disc
  static const Color navyHover = Color(0xFF2A2963);
  static const Color teal700 = Color(0xFF0B6F66);    // Secondary actions, success text
  static const Color sea600 = Color(0xFF0A6FAE);     // Links, focus ring
  static const Color gold500 = Color(0xFFE8A317);    // Tiny hero detail / spark on salt

  // Status Colors (§3.1)
  static const Color success = Color(0xFF0B7A4B);
  static const Color error = Color(0xFFB42318);
  static const Color warning = Color(0xFF9A6700);

  // Dark Theme Tokens (§3.1)
  static const Color saltDark = Color(0xFF0F1020);
  static const Color surfaceDark = Color(0xFF181936);
  static const Color surface2Dark = Color(0xFF22244A);
  static const Color borderDark = Color(0xFF3A3D6B);
  static const Color inkDark = Color(0xFFF3F4FA);
  static const Color inkMutedDark = Color(0xFFA9AEC8);
  static const Color navyDark = Color(0xFF2E2C6A);
  static const Color navyHoverDark = Color(0xFF3B3984);

  // Dynamic Theme Helpers
  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color getSalt(BuildContext context) =>
      isDark(context) ? saltDark : salt;

  static Color getSurface(BuildContext context) =>
      isDark(context) ? surfaceDark : surface;

  static Color getSurface2(BuildContext context) =>
      isDark(context) ? surface2Dark : surface2;

  static Color getBorder(BuildContext context) =>
      isDark(context) ? borderDark : border;

  static Color getInk(BuildContext context) =>
      isDark(context) ? inkDark : ink;

  static Color getInkMuted(BuildContext context) =>
      isDark(context) ? inkMutedDark : inkMuted;

  static Color getNavy(BuildContext context) =>
      isDark(context) ? navyDark : navy;

  // Backward-compatibility aliases
  static const Color background = salt;
  static const Color backgroundLight = salt;
  static const Color backgroundDark = saltDark;
  static const Color surfaceLight = surface;
  static const Color borderLight = border;
  static const Color borderDarkAlias = borderDark;
  static const Color surfaceElevated = surface2;
  static const Color surfaceSubtle = surface2;
  static const Color textPrimary = ink;
  static const Color textSecondary = inkMuted;
  static const Color textMuted = inkMuted;
  static const Color gold = gold500;
  static const Color goldLight = gold500;
  static const Color teal = teal700;
  static const Color tealLight = teal700;
  static const Color userBubble = navy;
  static const Color botBubble = surface;
  static const Color accent = sea600;
  static const Color accentIndigo = sea600;
  static const LinearGradient buttonGradient = logoGradient;

  static ThemeData get lightTheme => ThemeData(
        useMaterial3: true,
        fontFamily: 'Poppins',
        brightness: Brightness.light,
        scaffoldBackgroundColor: salt,
        colorScheme: const ColorScheme.light(
          primary: navy,
          secondary: teal700,
          surface: surface,
        ),
      );

  static ThemeData get darkTheme => ThemeData(
        useMaterial3: true,
        fontFamily: 'Poppins',
        brightness: Brightness.dark,
        scaffoldBackgroundColor: saltDark,
        colorScheme: const ColorScheme.dark(
          primary: navyDark,
          secondary: teal700,
          surface: surfaceDark,
        ),
      );
}

class TAWIRApp extends StatelessWidget {
  const TAWIRApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeModeNotifier,
      builder: (context, themeMode, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'TAWIR',
          themeMode: themeMode,
          theme: TawirTheme.lightTheme,
          darkTheme: TawirTheme.darkTheme,
          home: const IntroLogoScreen(),
        );
      },
    );
  }
}

class AppBackground extends StatelessWidget {
  const AppBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF070B14) : const Color(0xFFF8FAFC),
        gradient: isDark
            ? const RadialGradient(
                center: Alignment(0.0, -0.12),
                radius: 1.45,
                colors: [
                  Color(0xFF0F223D), // subtle deep sapphire ambient glow in center
                  Color(0xFF081426), // seamless twilight navy
                  Color(0xFF050811), // deep obsidian edge
                ],
                stops: [0.0, 0.55, 1.0],
              )
            : const RadialGradient(
                center: Alignment(0.0, -0.12),
                radius: 1.45,
                colors: [
                  Color(0xFFEEF5FF), // soft airy sky tint
                  Color(0xFFF1F5F9), // seamless slate
                  Color(0xFFF8FAFC), // edge
                ],
                stops: [0.0, 0.60, 1.0],
              ),
      ),
    );
  }
}


class IntroLogoScreen extends StatefulWidget {
  const IntroLogoScreen({super.key});

  @override
  State<IntroLogoScreen> createState() => _IntroLogoScreenState();
}

class _IntroLogoScreenState extends State<IntroLogoScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  late final Animation<double> _contentFade;
  late final Animation<double> _contentSlide;
  late final Animation<double> _glow;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );

    _contentFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(
        0.28,
        0.75,
        curve: Curves.easeOut,
      ),
    );

    _contentSlide = Tween<double>(
      begin: 20.0,
      end: 0.0,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(
          0.28,
          0.80,
          curve: Curves.easeOutCubic,
        ),
      ),
    );

    _glow = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(
          0.08,
          0.70,
          curve: Curves.easeInOut,
        ),
      ),
    );

    _controller.forward();
  }

  void _goToChatScreen() {
    if (!mounted || _navigated) return;
    _navigated = true;

    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (
          context,
          animation,
          secondaryAnimation,
        ) =>
            ChatScreen(config: Map<String, String>.from(defaultConfig)),
        transitionsBuilder: (
          context,
          animation,
          secondaryAnimation,
          child,
        ) {
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeInOut,
            ),
            child: child,
          );
        },
        transitionDuration: const Duration(milliseconds: 800),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final double logoWidth = (size.width * 0.48).clamp(210.0, 280.0);

    return Scaffold(
      backgroundColor: TawirTheme.background,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _goToChatScreen,
        child: Stack(
          fit: StackFit.expand,
          children: [
          const AppBackground(),
          IgnorePointer(
            child: AnimatedBuilder(
              animation: _glow,
              builder: (context, child) {
                return Center(
                  child: Container(
                    width: logoWidth * 1.6,
                    height: logoWidth * 1.25,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          (isDark ? const Color(0xFF0284C7) : const Color(0xFF38BDF8)).withValues(
                            alpha: 0.22 * _glow.value,
                          ),
                          (isDark ? const Color(0xFF059669) : const Color(0xFF34D399)).withValues(
                            alpha: 0.12 * _glow.value,
                          ),
                          Colors.transparent,
                        ],
                        stops: const [0.0, 0.52, 1.0],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SplashAnimation(
                    width: logoWidth,
                    height: logoWidth / (256 / 190),
                    backgroundColor: Colors.transparent,
                    onFinished: _goToChatScreen,
                  ),

                  SizedBox(height: size.height * 0.035),
                  FadeTransition(
                    opacity: _contentFade,
                    child: AnimatedBuilder(
                      animation: _contentSlide,
                      builder: (context, child) {
                        return Transform.translate(
                          offset: Offset(
                            0,
                            _contentSlide.value,
                          ),
                          child: child,
                        );
                      },
                      child: Column(
                        children: [
                          Text(
                            'TAWIR',
                            style: TextStyle(
                              color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                              fontSize: 34,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 9.5,
                              height: 1,
                            ),
                          ),

                          const SizedBox(height: 14),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              'A Conversational Agent for Pangasinan Language Preservation',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.8,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 28,
            child: FadeTransition(
              opacity: _contentFade,
              child: Text(
                'PANGASINAN',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.20),
                  fontSize: 7,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 3.5,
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


class IntroWelcomeScreen extends StatefulWidget {
  const IntroWelcomeScreen({super.key});

  @override
  State<IntroWelcomeScreen> createState() => _IntroWelcomeScreenState();
}

class _IntroWelcomeScreenState extends State<IntroWelcomeScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entryController;

  late final Animation<double> _fadeAnim;
  late final Animation<double> _logoScaleAnim;
  late final Animation<Offset> _slideAnim;

  @override
  void initState() {
    super.initState();

    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    _fadeAnim = CurvedAnimation(
      parent: _entryController,
      curve: const Interval(
        0.0,
        0.72,
        curve: Curves.easeOut,
      ),
    );

    _logoScaleAnim = Tween<double>(
      begin: 0.82,
      end: 1.0,
    ).animate(
      CurvedAnimation(
        parent: _entryController,
        curve: const Interval(
          0.0,
          0.62,
          curve: Curves.easeOutBack,
        ),
      ),
    );

    _slideAnim = Tween<Offset>(
      begin: const Offset(0, 0.055),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entryController,
        curve: const Interval(
          0.12,
          0.9,
          curve: Curves.easeOutCubic,
        ),
      ),
    );

    _entryController.forward();
  }

  void _continue() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          config: Map<String, String>.from(defaultConfig),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _entryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isSmallScreen = size.height < 700;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: TawirTheme.background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackground(),
          IgnorePointer(
            child: Align(
              alignment: const Alignment(0, -0.15),
              child: Container(
                width: size.width * 0.75,
                height: size.width * 0.75,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: TawirTheme.gold.withValues(
                        alpha: 0.07,
                      ),
                      blurRadius: 150,
                      spreadRadius: 35,
                    ),
                  ],
                ),
              ),
            ),
          ),

          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  24,
                  isSmallScreen ? 58 : 78,
                  24,
                  50,
                ),
                child: FadeTransition(
                  opacity: _fadeAnim,
                  child: SlideTransition(
                    position: _slideAnim,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedBuilder(
                            animation: _logoScaleAnim,
                            builder: (context, child) {
                              return Transform.scale(
                                scale: _logoScaleAnim.value,
                                child: Hero(
                                  tag: 'tawir_logo_hero',
                                  child: Material(
                                    color: Colors.transparent,
                                    child: Container(
                                      width: isSmallScreen ? 110 : 130,
                                      height: isSmallScreen ? 110 : 130,
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: isDark ? const Color(0xFF131D31) : Colors.white,
                                        border: Border.all(
                                          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                                          width: 1.5,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: const Color(0xFF0284C7).withValues(alpha: isDark ? 0.22 : 0.12),
                                            blurRadius: 28,
                                            spreadRadius: 2,
                                          ),
                                        ],
                                      ),
                                      child: Image.asset(
                                        'assets/images/tawir_logo.png',
                                        fit: BoxFit.contain,
                                        errorBuilder: (context, error, stackTrace) => const Icon(
                                          Icons.auto_awesome_rounded,
                                          color: Colors.white,
                                          size: 42,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),

                          SizedBox(height: isSmallScreen ? 25 : 31),
                          Text(
                            "WELCOME TO",
                            style: TextStyle(
                              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 4.0,
                            ),
                          ),

                          const SizedBox(height: 8),
                          Text(
                            "TAWIR",
                            style: TextStyle(
                              color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                              fontSize: isSmallScreen ? 36 : 44,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 8.5,
                              height: 0.95,
                              fontFamily: 'Poppins',
                            ),
                          ),

                          const SizedBox(height: 18),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 340),
                            child: Text(
                              "Preserving our pamana.\n"
                              "Connecting you to the heart of Pangasinan.",
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                                fontSize: 14,
                                height: 1.6,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),

                          const SizedBox(height: 36),
                          SizedBox(
                            width: 260,
                            height: 50,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isDark ? TawirTheme.navyDark : TawirTheme.navy,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                shadowColor: Colors.black38,
                              ),
                              onPressed: _continue,
                              child: const Text(
                                "GET STARTED",
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.5,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 80),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final Widget child;
  final VoidCallback? onPressed;

  const _PrimaryButton({
    required this.child,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: isDark ? TawirTheme.navyDark : TawirTheme.navy,
          foregroundColor: isDark ? TawirTheme.ink : Colors.white,
          disabledBackgroundColor: (isDark ? TawirTheme.navyDark : TawirTheme.navy).withValues(alpha: 0.35),
          disabledForegroundColor: Colors.white60,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20),
        ),
        onPressed: onPressed,
        child: child,
      ),
    );
  }
}

class ConfigScreen extends StatefulWidget {
  final Map<String, String>? initialConfig;
  final bool openedFromChat;

  const ConfigScreen({
    super.key,
    this.initialConfig,
    this.openedFromChat = false,
  });

  @override
  State<ConfigScreen> createState() => _ConfigScreenState();
}

class _ConfigScreenState extends State<ConfigScreen> {
  final TextEditingController _serverUrlCtrl = TextEditingController();
  final TextEditingController _modelCtrl = TextEditingController();
  bool _isTestingConnection = false;
  String? _connectionStatus;
  bool? _connectionSuccess;

  @override
  void initState() {
    super.initState();
    final initialUrl = widget.initialConfig?["serverUrl"] ?? "";
    _serverUrlCtrl.text = initialUrl.isNotEmpty ? initialUrl : kDefaultServerUrl;
    _modelCtrl.text = widget.initialConfig?["model"] ?? kDefaultModelName;
  }

  @override
  void dispose() {
    _serverUrlCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }


  Widget _buildInlineFeedback(bool isDark) {
    if (_connectionStatus == null) return const SizedBox.shrink();

    final Color statusColor = _connectionSuccess == true
        ? TawirTheme.success
        : (_connectionSuccess == false ? TawirTheme.error : TawirTheme.teal700);

    final IconData statusIcon = _connectionSuccess == true
        ? Icons.check_circle_rounded
        : (_connectionSuccess == false ? Icons.error_rounded : Icons.sync_rounded);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: isDark ? 0.12 : 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: statusColor.withValues(alpha: 0.35),
          width: 1.5,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(statusIcon, color: statusColor, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _connectionStatus!,
              style: TextStyle(
                color: statusColor,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: 1.35,
                fontFamily: 'Poppins',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _testConnection() async {
    var url = _serverUrlCtrl.text.trim();
    if (url.isEmpty) {
      setState(() {
        _connectionSuccess = false;
        _connectionStatus = "Ipaliket so URL na server antis mon suboken.";
      });
      return;
    }
    if (!url.startsWith("http://") && !url.startsWith("https://")) {
      url = "https://$url";
    }
    while (url.endsWith("/")) {
      url = url.substring(0, url.length - 1);
    }

    final probeBase = resolveBaseUrl(url);

    setState(() {
      _isTestingConnection = true;
      _connectionSuccess = null;
      _connectionStatus = "Sasalien so koneksyon ed server (sarag toy manggawa anggad 60 segundo)...";
    });

    try {
      final client = http.Client();
      final headers = <String, String>{};

      http.Response res;
      try {
        res = await client
            .get(Uri.parse("$probeBase/health"), headers: headers)
            .timeout(const Duration(seconds: 60));
      } catch (_) {
        res = await client
            .get(Uri.parse(probeBase), headers: headers)
            .timeout(const Duration(seconds: 20));
      }

      var detail = "";
      try {
        final info = jsonDecode(res.body);
        if (info is Map) {
          final modelName = info["model"];
          final parts = <String>[];
          if (modelName != null) {
            parts.add("Model: $modelName");
          }
          if (parts.isNotEmpty) {
            detail = " · ${parts.join(" · ")}";
          }
        }
      } catch (_) {}

      if (!mounted) return;
      final bool ok = res.statusCode < 500;
      setState(() {
        _isTestingConnection = false;
        _connectionSuccess = ok;
        _connectionStatus = ok
            ? "✔ Akasumpal ed server (${res.statusCode})$detail"
            : "✖ Server error (${res.statusCode})";
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isTestingConnection = false;
        _connectionSuccess = false;
        _connectionStatus = "✖ Ag-akasumpal ed server. Nengnengen so URL tan siguradwen ya aka-online so server.";
      });
    }
  }

  void _saveConfiguration() {
    final configData = <String, String>{
      "serverUrl": _serverUrlCtrl.text.trim(),
      "model": _modelCtrl.text.trim().isNotEmpty
          ? _modelCtrl.text.trim()
          : (widget.initialConfig?["model"] ?? kDefaultModelName),
    };

    Navigator.pop(context, configData);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final inkColor = isDark ? TawirTheme.inkDark : TawirTheme.ink;
    final surfaceColor = isDark ? TawirTheme.surfaceDark : TawirTheme.surface;
    final borderColor = isDark ? TawirTheme.borderDark : TawirTheme.border;

    return Scaffold(
      backgroundColor: isDark ? TawirTheme.saltDark : TawirTheme.salt,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackground(),
          SafeArea(
            child: Column(
              children: [
                // Top Navigation Bar (§5.6, C11)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Row(
                    children: [
                      TextButton.icon(
                        onPressed: () => Navigator.pop(context),
                        style: TextButton.styleFrom(
                          foregroundColor: inkColor,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(color: borderColor, width: 1.5),
                          ),
                          backgroundColor: surfaceColor,
                        ),
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: const Text(
                          "Ompawil",
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Text(
                        "TAWIR",
                        style: TextStyle(
                          color: inkColor,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),

                // Centered 560px Form Column (§5.6, C3, C9)
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Page Title (28px, 700 weight, Sentence case) (C1, C9)
                            Text(
                              "Ikonekta so TAWIR",
                              style: TextStyle(
                                color: inkColor,
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                fontFamily: 'Poppins',
                              ),
                            ),
                            const SizedBox(height: 24),

                            // Main Form Container Card (C2, C3)
                            Container(
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: surfaceColor,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: borderColor,
                                  width: 1.5,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x0814142B),
                                    blurRadius: 16,
                                    offset: Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  // Secondary Outlined Action: Test connection (§5.3, C4)
                                  SizedBox(
                                    height: 48,
                                    child: OutlinedButton.icon(
                                      onPressed: _isTestingConnection ? null : _testConnection,
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: TawirTheme.teal700,
                                        side: const BorderSide(
                                          color: TawirTheme.teal700,
                                          width: 1.5,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                      ),
                                      icon: _isTestingConnection
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: TawirTheme.teal700,
                                              ),
                                            )
                                          : const Icon(Icons.cable_rounded, size: 18),
                                      label: Text(
                                        _isTestingConnection
                                            ? "Sasalien so koneksyon..."
                                            : "Suboken so Koneksyon",
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: 0.2,
                                          fontFamily: 'Poppins',
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Inline Test Feedback (C7)
                                  _buildInlineFeedback(isDark),
                                ],
                              ),
                            ),

                            const SizedBox(height: 24),

                            // Primary Action: Save Settings (§5.3, C5)
                            _PrimaryButton(
                              onPressed: _saveConfiguration,
                              child: Text(
                                widget.openedFromChat ? "I-save tan Ompawil" : "I-save so Settings",
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.2,
                                  fontSize: 15,
                                  fontFamily: 'Poppins',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class TawirLoadingIndicator extends StatefulWidget {
  final bool isDark;
  final double height;

  const TawirLoadingIndicator({
    super.key,
    required this.isDark,
    this.height = 58,
  });

  @override
  State<TawirLoadingIndicator> createState() => _TawirLoadingIndicatorState();
}

class _TawirLoadingIndicatorState extends State<TawirLoadingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  static const int _frameCount = 103;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2700),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (int i = 0; i < _frameCount; i++) {
      final pad = i.toString().padLeft(3, '0');
      precacheImage(AssetImage('assets/images/loading/$pad.png'), context);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = widget.height * (256.0 / 190.0);

    final image = AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final progress = _controller.value * _frameCount;
        final frameA = progress.floor() % _frameCount;
        final frameB = (frameA + 1) % _frameCount;
        final fraction = progress - progress.floor();

        final padA = frameA.toString().padLeft(3, '0');
        final padB = frameB.toString().padLeft(3, '0');

        final double dissolveOpacity = fraction < 0.2
            ? 0.0
            : Curves.easeInOut.transform(((fraction - 0.2) / 0.8).clamp(0.0, 1.0));

        return SizedBox(
          width: width,
          height: widget.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                'assets/images/loading/$padA.png',
                width: width,
                height: widget.height,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
              if (dissolveOpacity > 0.0)
                Opacity(
                  opacity: dissolveOpacity,
                  child: Image.asset(
                    'assets/images/loading/$padB.png',
                    width: width,
                    height: widget.height,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
                ),
            ],
          ),
        );
      },
    );

    if (widget.isDark) {
      return image;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: image,
    );
  }
}

enum DevLogLevel { sys, req, res, sse, done, err }

class DevTerminalLog {
  final DateTime time;
  final DevLogLevel level;
  final String message;
  final String? detail;
  final int? latencyMs;

  DevTerminalLog({
    required this.time,
    required this.level,
    required this.message,
    this.detail,
    this.latencyMs,
  });

  String get levelTag => level.name.toUpperCase();
}

class ChatScreen extends StatefulWidget {
  final Map<String, String> config;
  const ChatScreen({super.key, required this.config});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with TickerProviderStateMixin {
  late Map<String, String> currentConfig;

  final GlobalKey<ScaffoldState> scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController inputCtrl = TextEditingController();
  final ScrollController scrollCtrl = ScrollController();
  final Map<String, List<Map<String, String>>> _sessionStorage = {};
  List<Map<String, dynamic>> chatSessions = [];

  String? currentSessionId;
  List<Map<String, String>> messages = [];
  bool isTyping = false;
  bool showArchived = false;

  // Streaming
  bool _awaitingFirstToken = false;
  http.Client? _activeClient;
  int _requestEpoch = 0; // bumped to abandon an in-flight reply

  // Sampling controls: the sliders start at the backend's own settings (tawir_modal.py).
  double _devTemperature = kDefaultTemperature;
  double _devTopP = kDefaultTopP;
  double _devMinP = kDefaultMinP;
  double _devRepeatPenalty = kDefaultRepeatPenalty;
  double _devFrequencyPenalty = kDefaultFrequencyPenalty;
  int _devMaxTokens = kDefaultMaxTokens;
  int? _devSeed = kDefaultSeed;
  // Sampling numbers are sent only after the user changes them; until then the backend's settings apply.
  bool _devTouched = false;

  // Dev Terminal Monitoring
  final List<DevTerminalLog> _devLogs = [];

  void _logDev(DevLogLevel level, String message, {String? detail, int? latencyMs}) {
    final entry = DevTerminalLog(
      time: DateTime.now(),
      level: level,
      message: message,
      detail: detail,
      latencyMs: latencyMs,
    );
    if (_devLogs.length >= 350) {
      _devLogs.removeAt(0);
    }
    _devLogs.add(entry);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _pingHealthFromDev() async {
    final serverUrl = currentConfig["serverUrl"]?.trim() ?? "";
    if (serverUrl.isEmpty) {
      _logDev(DevLogLevel.err, "Health check failed: Server URL is not configured");
      return;
    }
    final healthUrl = "${resolveBaseUrl(serverUrl)}/health";
    _logDev(DevLogLevel.req, "GET $healthUrl (ping health check)");
    final sw = Stopwatch()..start();
    try {
      final res = await http.get(Uri.parse(healthUrl)).timeout(const Duration(seconds: 15));
      sw.stop();
      if (res.statusCode == 200) {
        _logDev(
          DevLogLevel.res,
          "HTTP 200 OK (${sw.elapsedMilliseconds}ms) -> ${res.body}",
          latencyMs: sw.elapsedMilliseconds,
        );
      } else {
        _logDev(
          DevLogLevel.err,
          "HTTP ${res.statusCode} (${sw.elapsedMilliseconds}ms) -> ${res.body}",
          latencyMs: sw.elapsedMilliseconds,
        );
      }
    } catch (e) {
      sw.stop();
      _logDev(DevLogLevel.err, "GET /health error (${sw.elapsedMilliseconds}ms): $e");
    }
  }

  bool get _showTypingRow => isTyping && _awaitingFirstToken;

  @override
  void initState() {
    super.initState();
    currentConfig = Map<String, String>.from(widget.config);
    _logDev(DevLogLevel.sys, "TAWIR client initialized");
    _logDev(DevLogLevel.sys, "Active Server: ${currentConfig["serverUrl"] ?? kDefaultServerUrl}");
    _logDev(DevLogLevel.sys, "Model File: ${currentConfig["model"] ?? kDefaultModelName}");
  }

  @override
  void dispose() {
    _requestEpoch++;
    _activeClient?.close();
    inputCtrl.dispose();
    scrollCtrl.dispose();
    super.dispose();
  }

  Map<String, String> _jsonHeaders({String? accept}) {
    final headers = <String, String>{"Content-Type": "application/json"};
    if (accept != null) {
      headers["Accept"] = accept;
    }
    return headers;
  }

  /// Sliding window of recent turns (error replies left out). No system prompt is sent: the backend
  /// adds the training system line itself and drops the oldest turns that do not fit its context.
  List<Map<String, String>> _buildApiMessages(List<Map<String, String>> source) {
    final history = source.where((m) => m["error"] != "1").toList();
    final apiMessages = <Map<String, String>>[];

    // Budget context for Pangasinan high subword fertility.
    final kept = historyWindow(history, kMaxHistoryTurns);

    for (final m in kept) {
      apiMessages.add({
        "role": m["role"] ?? "user",
        "content": m["text"] ?? "",
      });
    }
    return apiMessages;
  }

  /// Abandons the reply in progress (new chat, switch, stop...). Keeps
  /// whatever text already arrived and closes the connection, which also stops
  /// the server from generating.
  void _cancelActiveRequest() {
    if (!isTyping && _activeClient == null) return;
    _requestEpoch++;
    _activeClient?.close();
    _activeClient = null;
    isTyping = false;
    _awaitingFirstToken = false;
    if (currentSessionId != null) {
      _sessionStorage[currentSessionId!] = List.from(messages);
    }
  }

  void _stopGeneration() {
    if (!isTyping) return;
    setState(_cancelActiveRequest);
  }

  Future<void> sendMessage(String text) async {
    if (text.trim().isEmpty || isTyping) return;

    final userText = text.trim();

    // Passphrase check to unlock unlimited requests
    if (RequestLimiter.isPassphrase(userText)) {
      inputCtrl.clear();
      RequestLimiter.setUnlimited(true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF0F172A),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Color(0xFF10B981), width: 1.5),
            ),
            content: const Row(
              children: [
                Icon(Icons.verified_rounded, color: Color(0xFF10B981), size: 22),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    "Mablin Tawir! Na-unlock lay anggapoy limit ya Tawir.",
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'Poppins',
                    ),
                  ),
                ),
              ],
            ),
            duration: const Duration(seconds: 4),
          ),
        );
      }
      return;
    }

    // Rate limit check: 5 requests max per user unless unlocked
    if (!RequestLimiter.canSendRequest()) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (dialogCtx) => _buildRateLimitDialog(dialogCtx),
        );
      }
      return;
    }

    RequestLimiter.incrementRequestCount();

    if (currentSessionId == null) {
      currentSessionId = DateTime.now().millisecondsSinceEpoch.toString();

      chatSessions.insert(0, {
        "id": currentSessionId,
        "title": userText.length > 25
            ? "${userText.substring(0, 25)}..."
            : userText,
        "date": "Just now",
        "isArchived": false,
      });

      _sessionStorage[currentSessionId!] = [];
    }

    inputCtrl.clear();

    setState(() {
      messages.add({
        "role": "user",
        "text": userText,
      });
      isTyping = true;
      _awaitingFirstToken = true;
    });
    _scrollToBottom();

    // Everything below writes to this session's list only, and only while
    // the request is still the current one.
    final sessionId = currentSessionId!;
    final target = messages;
    final epoch = ++_requestEpoch;
    bool isCurrent() => mounted && epoch == _requestEpoch;

    final client = http.Client();
    _activeClient = client;

    final serverUrl = currentConfig["serverUrl"]?.trim() ?? "";
    final modelName = currentConfig["model"]?.trim().isNotEmpty == true
        ? currentConfig["model"]!.trim()
        : kDefaultModelName;

    final body = <String, dynamic>{
      "model": modelName,
      "messages": _buildApiMessages(target),
      // Sent only after the user changes them; otherwise the backend's own settings apply.
      if (_devTouched) ...{
        "temperature": _devTemperature,
        "top_p": _devTopP,
        "min_p": _devMinP,
        "max_tokens": _devMaxTokens,
        "repeat_penalty": _devRepeatPenalty,
        "frequency_penalty": _devFrequencyPenalty,
        // null means "no fixed seed"; a missing key means the backend's seed (42).
        "seed": _devSeed,
      },
    };

    final requestStartTime = DateTime.now();
    _logDev(
      DevLogLevel.req,
      "POST /v1/agent | prompt: \"${userText.replaceAll('\n', ' ')}\"",
      detail: "model: $modelName${_devTouched ? '' : ' | backend settings (numbers below not sent)'} | temp: ${_devTemperature.toStringAsFixed(2)} | top_p: ${_devTopP.toStringAsFixed(2)} | min_p: ${_devMinP.toStringAsFixed(2)} | rep_p: ${_devRepeatPenalty.toStringAsFixed(2)} | max_tok: $_devMaxTokens${_devSeed != null ? ' | seed: $_devSeed' : ''}",
    );

    var result = _AgentResult();
    try {
      if (serverUrl.isEmpty) {
        _logDev(DevLogLevel.err, "Request aborted: Server URL is not configured");
        result = _AgentResult()
          ..text = "Connection error: Server URL is not configured."
          ..isError = true;
      } else {
        result = await _streamFromAgent(
              client: client,
              serverUrl: serverUrl,
              body: body,
              target: target,
              isCurrent: isCurrent,
              requestStartTime: requestStartTime,
            ) ??
            await _completeWithoutStreaming(client, serverUrl, body);
      }
    } catch (e) {
      if (!isCurrent()) return; // stopped or moved on: nothing to report
      _logDev(DevLogLevel.err, "Connection exception: $e");
      result = _AgentResult()
        ..text = "Connection error: $e"
        ..isError = true;
    } finally {
      if (identical(_activeClient, client)) {
        _activeClient = null;
      }
      client.close();
    }

    if (!isCurrent()) return;

    final bubble = result.bubble;
    final partial = bubble?["text"] ?? "";
    String finalText;
    if (result.isError && partial.isNotEmpty) {
      finalText = "$partial\n\n${result.text}";
    } else if (result.text.isNotEmpty) {
      finalText = result.text;
    } else if (partial.isNotEmpty) {
      finalText = partial;
    } else {
      finalText = "No response content received.";
    }

    setState(() {
      isTyping = false;
      _awaitingFirstToken = false;

      final msg = bubble ?? <String, String>{"role": "assistant"};
      msg["text"] = finalText;
      if (result.isError) {
        msg["error"] = "1";
      }
      if (bubble == null) {
        target.add(msg);
      }
    });

    _sessionStorage[sessionId] = List.from(target);
    _scrollToBottom();
  }

  Widget _buildRateLimitDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final codeCtrl = TextEditingController();
    bool obscure = true;

    return StatefulBuilder(
      builder: (context, setDialogState) {
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
              width: 1.5,
            ),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.lock_clock_rounded, color: Color(0xFFF59E0B), size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  "Limit na Request",
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'Poppins',
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "Naabot mo lay limit ya 5 requests per user.\nPian makapantultuloy ya anggapoy limit, i-type so passcode.",
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                  fontFamily: 'Poppins',
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: codeCtrl,
                obscureText: obscure,
                enableSuggestions: false,
                autocorrect: false,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 14,
                  color: isDark ? Colors.white : Colors.black87,
                ),
                decoration: InputDecoration(
                  hintText: "Passcode",
                  hintStyle: TextStyle(
                    color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
                    fontFamily: 'Poppins',
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                      size: 18,
                      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                    ),
                    onPressed: () {
                      setDialogState(() {
                        obscure = !obscure;
                      });
                    },
                  ),
                  filled: true,
                  fillColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Color(0xFF0EA5E9), width: 1.8),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                "I-kansela",
                style: TextStyle(
                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  fontFamily: 'Poppins',
                ),
              ),
            ),
            FilledButton(
              onPressed: () {
                if (RequestLimiter.isPassphrase(codeCtrl.text)) {
                  RequestLimiter.setUnlimited(true);
                  Navigator.of(context).pop();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: const Color(0xFF0F172A),
                      behavior: SnackBarBehavior.floating,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: Color(0xFF10B981), width: 1.5),
                      ),
                      content: const Text(
                        "🎉 Mablin Tawir! Na-unlock lay anggapoy limit ya Tawir.",
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontFamily: 'Poppins'),
                      ),
                    ),
                  );
                  setState(() {});
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text("Aliwan duga so passcode."),
                      duration: Duration(seconds: 2),
                    ),
                  );
                }
              },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0EA5E9),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text(
                "I-unlock",
                style: TextStyle(fontWeight: FontWeight.w600, fontFamily: 'Poppins'),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Streams a reply from the backend's /v1/agent endpoint (Server-Sent Events: token, done and
  /// error). Returns null if the server doesn't have that endpoint, so the caller can fall back to
  /// /v1/chat/completions.
  Future<_AgentResult?> _streamFromAgent({
    required http.Client client,
    required String serverUrl,
    required Map<String, dynamic> body,
    required List<Map<String, String>> target,
    required bool Function() isCurrent,
    required DateTime requestStartTime,
  }) async {
    final request = http.Request("POST", Uri.parse(resolveAgentEndpoint(serverUrl)))
      ..headers.addAll(_jsonHeaders(accept: "text/event-stream"))
      ..body = jsonEncode(body);

    final response = await client.send(request).timeout(kFirstByteTimeout);
    _logDev(
      DevLogLevel.res,
      "HTTP ${response.statusCode} | Content-Type: ${response.headers['content-type'] ?? 'unknown'}",
    );

    if (response.statusCode == 404 || response.statusCode == 405) {
      await response.stream.drain<void>();
      return null;
    }
    if (response.statusCode != 200) {
      final errorBody = await response.stream.bytesToString();
      _logDev(DevLogLevel.err, "HTTP ${response.statusCode}: $errorBody");
      return _AgentResult()
        ..text = "Error (${response.statusCode}): $errorBody"
        ..isError = true;
    }

    final result = _AgentResult();
    var tokenCount = 0;

    void handleEvent(String event, Map<String, dynamic> data) {
      if (!isCurrent()) return;

      if (event == "token") {
        final piece = data["text"]?.toString() ?? "";
        if (piece.isEmpty) return;
        if (tokenCount == 0) {
          final ttft = DateTime.now().difference(requestStartTime).inMilliseconds;
          _logDev(DevLogLevel.sse, "SSE first token arrived (TTFT: ${ttft}ms)");
        }
        setState(() {
          final bubble = result.bubble;
          if (bubble == null) {
            final created = <String, String>{
              "role": "assistant",
              "text": piece,
            };
            result.bubble = created;
            target.add(created);
            _awaitingFirstToken = false;
          } else {
            bubble["text"] = (bubble["text"] ?? "") + piece;
          }
        });
        tokenCount++;
        if (tokenCount == 1 || tokenCount % 20 == 0) {
          _scrollToBottom();
        }
      } else if (event == "done") {
        result.sawDone = true;
        result.text = data["text"]?.toString() ?? "";
        final elapsed = DateTime.now().difference(requestStartTime).inMilliseconds;
        _logDev(
          DevLogLevel.done,
          "SSE done: finished in ${elapsed}ms | tokens: $tokenCount",
          latencyMs: elapsed,
        );
      } else if (event == "error") {
        result.isError = true;
        result.text = "Error: ${data["message"] ?? "server error"}";
        _logDev(DevLogLevel.err, "SSE error: ${data["message"] ?? "server error"}");
      }
    }

    String eventName = "message";
    final dataLines = <String>[];

    void dispatch() {
      if (dataLines.isEmpty) {
        eventName = "message";
        return;
      }
      final raw = dataLines.join("\n");
      dataLines.clear();
      final name = eventName;
      eventName = "message";
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          handleEvent(name, decoded);
        }
      } catch (_) {
        // Ignore a malformed event rather than dropping the whole reply.
      }
    }

    await for (final line in response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(kStreamIdleTimeout)) {
      if (!isCurrent()) break;
      if (line.isEmpty) {
        dispatch();
      } else if (line.startsWith(":")) {
        continue; // SSE comment / keep-alive
      } else if (line.startsWith("event:")) {
        eventName = line.substring(6).trim();
      } else if (line.startsWith("data:")) {
        dataLines.add(line.substring(5).trimLeft());
      }
    }
    dispatch();

    if (!result.sawDone && !result.isError && result.bubble == null) {
      result
        ..text = "The connection closed before Tawir answered. Please try again."
        ..isError = true;
    }
    return result;
  }

  /// Without /v1/agent: one plain OpenAI-style request to /v1/chat/completions, no streaming.
  Future<_AgentResult> _completeWithoutStreaming(
    http.Client client,
    String serverUrl,
    Map<String, dynamic> body,
  ) async {
    final response = await client
        .post(
          Uri.parse(resolveEndpoint(serverUrl)),
          headers: _jsonHeaders(),
          body: jsonEncode(body),
        )
        .timeout(kFirstByteTimeout);

    final result = _AgentResult();
    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      result.text =
          data["choices"]?[0]?["message"]?["content"]?.toString().trim() ??
              "No response content received.";
    } else {
      result
        ..text = "Error (${response.statusCode}): ${response.body}"
        ..isError = true;
    }
    return result;
  }

  void _copyToClipboard(String text, {String message = "Copied to clipboard"}) {
    Clipboard.setData(ClipboardData(text: text));
    _showSnack(message);
  }


  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: TawirTheme.surfaceElevated,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: TawirTheme.teal.withValues(alpha: 0.4)),
        ),
        content: Text(message, style: const TextStyle(color: Colors.white, fontSize: 12)),
        duration: const Duration(seconds: 2),
      ),
    );
  }



  void showDevInspectorSheet({int initialTab = 0}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lastUserMsg = messages.lastWhere(
      (m) => m["role"] == "user",
      orElse: () => {},
    )["text"];
    final lastAssistantMsg = messages.lastWhere(
      (m) => m["role"] == "assistant",
      orElse: () => {},
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return _DevTerminalSheet(
          initialTab: initialTab,
          isDark: isDark,
          currentConfig: currentConfig,
          messages: messages,
          lastUserMsg: lastUserMsg,
          lastAssistantMsg: lastAssistantMsg,
          isTyping: isTyping,
          devTemperature: _devTemperature,
          devTopP: _devTopP,
          devMinP: _devMinP,
          devRepeatPenalty: _devRepeatPenalty,
          devFrequencyPenalty: _devFrequencyPenalty,
          devMaxTokens: _devMaxTokens,
          devSeed: _devSeed,
          onUpdateDevParams: ({
            double? temperature,
            double? topP,
            double? minP,
            double? repeatPenalty,
            double? frequencyPenalty,
            int? maxTokens,
            int? seed,
            bool clearSeed = false,
          }) {
            setState(() {
              _devTouched = true;
              if (temperature != null) _devTemperature = temperature;
              if (topP != null) _devTopP = topP;
              if (minP != null) _devMinP = minP;
              if (repeatPenalty != null) _devRepeatPenalty = repeatPenalty;
              if (frequencyPenalty != null) _devFrequencyPenalty = frequencyPenalty;
              if (maxTokens != null) _devMaxTokens = maxTokens;
              if (clearSeed) {
                _devSeed = null;
              } else if (seed != null) {
                _devSeed = seed;
              }
            });
            _logDev(
              DevLogLevel.sys,
              "Tuned model parameters -> temp: ${_devTemperature.toStringAsFixed(2)} · top_p: ${_devTopP.toStringAsFixed(2)} · min_p: ${_devMinP.toStringAsFixed(2)} · rep_p: ${_devRepeatPenalty.toStringAsFixed(2)} · max_tokens: $_devMaxTokens${_devSeed != null ? ' · seed: $_devSeed' : ''}",
            );
          },
          logs: _devLogs,
          onClearLogs: () {
            setState(() {
              _devLogs.clear();
            });
          },
          onPingHealth: _pingHealthFromDev,
          onCopyLogs: () {
            final buffer = StringBuffer();
            buffer.writeln("=== TAWIR DEV TERMINAL LOGS ===");
            buffer.writeln("Exported at: ${DateTime.now().toIso8601String()}");
            buffer.writeln("Server: ${currentConfig["serverUrl"] ?? kDefaultServerUrl}");
            buffer.writeln("================================");
            for (final l in _devLogs) {
              final ts = "${l.time.hour.toString().padLeft(2, '0')}:${l.time.minute.toString().padLeft(2, '0')}:${l.time.second.toString().padLeft(2, '0')}.${l.time.millisecond.toString().padLeft(3, '0')}";
              buffer.writeln("[$ts] [${l.levelTag}] ${l.message}");
              if (l.detail != null) {
                buffer.writeln("       └─ ${l.detail}");
              }
            }
            _copyToClipboard(buffer.toString(), message: "Terminal logs copied to clipboard");
          },
        );
      },
    );
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 100), () {
      if (scrollCtrl.hasClients) {
        scrollCtrl.animateTo(
          scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _startNewChat() {
    _cancelActiveRequest();
    setState(() {
      currentSessionId = null;
      messages = [];
    });
    Navigator.pop(context);
  }

  void _switchSession(String sessionId) {
    _cancelActiveRequest();
    setState(() {
      currentSessionId = sessionId;
      messages = List.from(_sessionStorage[sessionId] ?? []);
    });
    Navigator.pop(context);
    _scrollToBottom();
  }
  void _toggleArchiveSession(String sessionId) {
    if (sessionId == currentSessionId) {
      _cancelActiveRequest();
    }
    setState(() {
      final session = chatSessions.firstWhere((s) => s["id"] == sessionId);
      final bool currentlyArchived = session["isArchived"] ?? false;
      session["isArchived"] = !currentlyArchived;

      if (!currentlyArchived && currentSessionId == sessionId) {
        currentSessionId = null;
        messages.clear();
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: TawirTheme.surfaceElevated,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: TawirTheme.teal.withValues(alpha: 0.4)),
        ),
        content: Text(
          chatSessions.firstWhere((s) => s["id"] == sessionId)["isArchived"]
              ? "Conversation archived"
              : "Conversation unarchived",
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _renameSession(String sessionId) {
    final session = chatSessions.firstWhere((s) => s["id"] == sessionId);
    final TextEditingController renameCtrl = TextEditingController(text: session["title"]);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF0A111E),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
        title: const Text("Rename Conversation", style: TextStyle(color: Colors.white, fontSize: 16)),
        content: TextField(
          controller: renameCtrl,
          style: const TextStyle(color: Colors.white, fontSize: 14),
          decoration: InputDecoration(
            hintText: "Enter new title...",
            hintStyle: const TextStyle(color: Color(0xFF64748B)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: TawirTheme.teal),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancel", style: TextStyle(color: Colors.white60)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: TawirTheme.teal,
              foregroundColor: TawirTheme.backgroundDark,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () {
              if (renameCtrl.text.trim().isNotEmpty) {
                setState(() {
                  session["title"] = renameCtrl.text.trim();
                });
              }
              Navigator.pop(context);
            },
            child: const Text("Save", style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  void _deleteSession(String sessionId) {
    if (sessionId == currentSessionId) {
      _cancelActiveRequest();
    }
    setState(() {
      _sessionStorage.remove(sessionId);
      chatSessions.removeWhere((session) => session["id"] == sessionId);

      if (currentSessionId == sessionId) {
        currentSessionId = null;
        messages.clear();
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: TawirTheme.surfaceElevated,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: TawirTheme.teal.withValues(alpha: 0.4)),
        ),
        content: const Text("Conversation deleted", style: TextStyle(color: Colors.white, fontSize: 12)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _buildChatInputBar(bool isDark, {required bool isCentered, Key? key}) {
    final double buttonSize = isCentered ? 42 : 40;

    final pill = Container(
      height: isCentered ? 56 : 52,
      padding: EdgeInsets.only(
        left: isCentered ? 20 : 16,
        right: 8,
        top: isCentered ? 6 : 5,
        bottom: isCentered ? 6 : 5,
      ),
      decoration: BoxDecoration(
        color: isDark ? TawirTheme.surfaceDark : TawirTheme.surface,
        borderRadius: BorderRadius.circular(isCentered ? 28 : 26),
        border: Border.all(
          color: isDark ? TawirTheme.borderDark : TawirTheme.border,
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? (isCentered ? 0.35 : 0.18) : 0.08),
            blurRadius: isCentered ? 18 : 8,
            offset: Offset(0, isCentered ? 4 : 2),
          ),
        ],
      ),
      child: Row(
        children: [
          // Main Text Input (§5.2, §5.5, H4)
          Expanded(
            child: Center(
              child: TextField(
                controller: inputCtrl,
                style: TextStyle(
                  color: isDark ? TawirTheme.inkDark : TawirTheme.ink,
                  fontSize: 15,
                  fontFamily: 'Poppins',
                ),
                decoration: InputDecoration(
                  hintText: "Mantepet ed TAWIR...",
                  hintStyle: TextStyle(
                    color: isDark ? TawirTheme.inkMutedDark : TawirTheme.inkMuted,
                    fontSize: 14,
                    fontFamily: 'Poppins',
                  ),
                  border: InputBorder.none,
                  isDense: true,
                ),
                onSubmitted: sendMessage,
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Solid Navy Primary Send / Red Stop Button (§5.3, H9)
          Tooltip(
            message: isTyping ? "Tonda (Stop)" : "Ipaawit (Send)",
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: isTyping
                    ? _stopGeneration
                    : () => sendMessage(inputCtrl.text),
                child: Container(
                  width: buttonSize,
                  height: buttonSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isTyping
                        ? TawirTheme.error
                        : (isDark ? TawirTheme.navyDark : TawirTheme.navy),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x1414142B),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(
                    isTyping ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                    color: isDark && !isTyping ? TawirTheme.ink : Colors.white,
                    size: 20,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (isCentered) {
      return Center(
        key: key,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: pill,
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        key: key,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: pill,
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingRow(bool isDark, {Key? key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.only(left: 4, bottom: 16, top: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          TawirLoadingIndicator(
            isDark: isDark,
            height: 58,
          ),
          const SizedBox(width: 10),
          Text(
            "Mannononot si Tawir",
            style: TextStyle(
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
              fontSize: 13,
              fontStyle: FontStyle.italic,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatMessageItem(Map<String, String> msg, int index, bool isDark) {
    final isUser = msg["role"] == "user";
    final text = msg["text"] ?? "";

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            Container(
              width: 36,
              height: 36,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark ? const Color(0xFF181936) : const Color(0xFFF1F3F6),
                border: Border.all(
                  color: isDark ? TawirTheme.borderDark : TawirTheme.border,
                  width: 1.5,
                ),
              ),
              child: Image.asset(
                'assets/images/tawir_logo.png',
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) => Icon(
                  Icons.chat_bubble_outline_rounded,
                  color: isDark ? TawirTheme.gold500 : TawirTheme.teal700,
                  size: 16,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isUser
                    ? (isDark ? TawirTheme.navyDark : TawirTheme.navy)
                    : (isDark ? const Color(0xFF162032) : Colors.white),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(16),
                  topRight: const Radius.circular(16),
                  bottomLeft: Radius.circular(isUser ? 16 : 4),
                  bottomRight: Radius.circular(isUser ? 4 : 16),
                ),
                border: isUser
                    ? null
                    : Border.all(color: isDark ? const Color(0xFF243044) : const Color(0xFFE2E8F0)),
                boxShadow: isUser
                    ? [
                        BoxShadow(
                          color: const Color(0xFF0284C7).withValues(alpha: isDark ? 0.35 : 0.20),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : [
                        BoxShadow(
                          color: isDark ? const Color(0x1F000000) : const Color(0x06000000),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      text,
                      style: TextStyle(
                        color: isUser ? Colors.white : (isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A)),
                        fontSize: 13.5,
                        fontWeight: isUser ? FontWeight.w500 : FontWeight.normal,
                        height: 1.4,
                      ),
                    ),
                  if (!isUser) ...[
                    // Copy once the answer is complete, not mid-stream.
                    if (!(isTyping && index == messages.length - 1)) ...[
                      const SizedBox(height: 8),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            onTap: () => _copyToClipboard(text),
                            child: const Icon(Icons.copy_rounded, size: 13, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileActionMenu(BuildContext context, bool isDark) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? TawirTheme.surfaceDark : TawirTheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? TawirTheme.borderDark : TawirTheme.border,
          width: 1.5,
        ),
      ),
      child: PopupMenuButton<String>(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        padding: EdgeInsets.zero,
        tooltip: "Saray Aksyon (Menu)",
        icon: Icon(
          Icons.more_vert_rounded,
          color: isDark ? TawirTheme.inkDark : TawirTheme.ink,
          size: 20,
        ),
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: isDark ? const Color(0xFF243044) : const Color(0xFFE2E8F0),
            width: 1.5,
          ),
        ),
        elevation: 8,
        offset: const Offset(0, 52),
        onSelected: (value) async {
          if (value == 'new_chat') {
            _cancelActiveRequest();
            setState(() {
              messages = [];
              if (currentSessionId != null) {
                _sessionStorage[currentSessionId!] = [];
              }
            });
          } else if (value == 'theme') {
            appThemeModeNotifier.value = isDark ? ThemeMode.light : ThemeMode.dark;
          } else if (value == 'config') {
            showDevInspectorSheet(initialTab: 1);
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem<String>(
            value: 'new_chat',
            height: 48,
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.add_comment_rounded,
                    color: Color(0xFF0284C7),
                    size: 17,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    "Balon Tongtongan",
                    style: TextStyle(
                      color: isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const PopupMenuDivider(height: 1),
          PopupMenuItem<String>(
            value: 'config',
            height: 48,
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.tune_rounded,
                    color: Color(0xFF0284C7),
                    size: 17,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    "Konpigurasyon (Sampling)",
                    style: TextStyle(
                      color: isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const PopupMenuDivider(height: 1),
          PopupMenuItem<String>(
            value: 'theme',
            height: 48,
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFFF59E0B).withValues(alpha: 0.15)
                        : const Color(0xFF6366F1).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                    color: isDark ? const Color(0xFFFBBF24) : const Color(0xFF4F46E5),
                    size: 17,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    isDark ? "Light Mode" : "Dark Mode",
                    style: TextStyle(
                      color: isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final displayedSessions = chatSessions.where((s) => (s["isArchived"] ?? false) == showArchived).toList();
    final hasMessages = messages.isNotEmpty || _showTypingRow;
    final screenWidth = MediaQuery.of(context).size.width;
    final isCompact = screenWidth < 520;

    return Scaffold(
      key: scaffoldKey,
      backgroundColor: isDark ? const Color(0xFF0B1120) : const Color(0xFFFAFBFC),
      drawer: Drawer(
        backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  children: [
                    SizedBox(
                      width: 38,
                      height: 28,
                      child: Image.asset(
                        'assets/images/tawir_logo.png',
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) => Icon(
                          Icons.chat_bubble_outline_rounded,
                          color: isDark ? TawirTheme.gold500 : TawirTheme.teal700,
                          size: 20,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      "TAWIR",
                      style: TextStyle(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0), height: 1),

              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: [
                    Container(
                      width: double.infinity,
                      height: 48,
                      decoration: BoxDecoration(
                        color: isDark ? TawirTheme.navyDark : TawirTheme.navy,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: (isDark ? Colors.black : TawirTheme.navy).withValues(alpha: 0.18),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: _startNewChat,
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.add_rounded, size: 19, color: Colors.white),
                              SizedBox(width: 8),
                              Text(
                                "Balon Tongtongan",
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => showArchived = false),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: !showArchived ? const Color(0xFF0284C7) : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Tooltip(
                            message: "Tongtongan",
                            child: Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 19,
                              color: !showArchived
                                  ? (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7))
                                  : (isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => showArchived = true),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: showArchived ? const Color(0xFF0284C7) : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Tooltip(
                            message: "Awaran (History)",
                            child: Icon(
                              Icons.history_rounded,
                              size: 21,
                              color: showArchived
                                  ? (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7))
                                  : (isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),

              Expanded(
                child: displayedSessions.isEmpty
                    ? Center(
                  child: Icon(
                    showArchived ? Icons.inventory_2_outlined : Icons.forum_outlined,
                    size: 42,
                    color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                  ),
                )
                    : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: displayedSessions.length,
                  itemBuilder: (context, index) {
                    final session = displayedSessions[index];
                    final sessionId = session["id"];
                    final isSelected = sessionId == currentSessionId;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: isSelected ? (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)) : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        leading: Icon(
                          showArchived ? Icons.archive_outlined : Icons.history_rounded,
                          color: Colors.white54,
                          size: 18,
                        ),
                        title: Text(
                          session["title"] ?? "",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isSelected ? (isDark ? Colors.white : const Color(0xFF0F172A)) : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155)),
                            fontSize: 13,
                            fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                        subtitle: Text(
                          session["date"] ?? "",
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                        ),
                        trailing: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert_rounded, color: Color(0xFF94A3B8), size: 16),
                          color: const Color(0xFF0F172A),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                          ),
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'rename',
                              child: const Row(
                                children: [
                                  Icon(Icons.edit_outlined, color: Colors.white70, size: 16),
                                  SizedBox(width: 8),
                                  Text("Rename", style: TextStyle(color: Colors.white, fontSize: 12)),
                                ],
                              ),
                            ),
                            PopupMenuItem(
                              value: 'archive',
                              child: Row(
                                children: [
                                  Icon(
                                    showArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
                                    color: Colors.white70,
                                    size: 16,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(showArchived ? "Unarchive" : "Archive", style: const TextStyle(color: Colors.white, fontSize: 12)),
                                ],
                              ),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: const Row(
                                children: [
                                  Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 16),
                                  SizedBox(width: 8),
                                  Text("Delete", style: TextStyle(color: Colors.redAccent, fontSize: 12)),
                                ],
                              ),
                            ),
                          ],
                          onSelected: (value) {
                            if (value == 'rename') {
                              _renameSession(sessionId);
                            } else if (value == 'archive') {
                              _toggleArchiveSession(sessionId);
                            } else if (value == 'delete') {
                              _deleteSession(sessionId);
                            }
                          },
                        ),
                        onTap: () => _switchSession(sessionId),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      body: Stack(
        children: [
          const AppBackground(),
          SafeArea(
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF0F172A).withValues(alpha: 0.92) : Colors.white.withValues(alpha: 0.90),
                    border: Border(
                      bottom: BorderSide(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: isDark ? TawirTheme.surfaceDark : TawirTheme.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: isDark ? TawirTheme.borderDark : TawirTheme.border, width: 1.5),
                        ),
                        child: IconButton(
                          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                          padding: EdgeInsets.zero,
                          icon: Icon(Icons.menu_rounded, color: isDark ? TawirTheme.inkDark : TawirTheme.ink, size: 20),
                          onPressed: () {
                            scaffoldKey.currentState?.openDrawer();
                          },
                          tooltip: "Saray History na Tongtong (History)",
                        ),
                      ),
                      const SizedBox(width: 14),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRect(
                            child: AnimatedSize(
                              duration: const Duration(milliseconds: 380),
                              curve: Curves.easeOutCubic,
                              alignment: Alignment.centerLeft,
                              child: hasMessages
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        AnimatedOpacity(
                                          opacity: hasMessages ? 1.0 : 0.0,
                                          duration: const Duration(milliseconds: 320),
                                          curve: Curves.easeOut,
                                          child: Container(
                                            width: 28,
                                            height: 28,
                                            margin: const EdgeInsets.only(right: 9),
                                            child: Image.asset(
                                              'assets/images/tawir_logo.png',
                                              fit: BoxFit.contain,
                                              errorBuilder: (context, error, stackTrace) => Icon(
                                                Icons.chat_bubble_outline_rounded,
                                                color: isDark ? TawirTheme.gold500 : TawirTheme.teal700,
                                                size: 20,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ),
                          Text(
                            "TAWIR",
                            style: TextStyle(
                              color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                              fontFamily: 'Poppins',
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      if (isCompact)
                        _buildMobileActionMenu(context, isDark)
                      else ...[
                        Container(
                          decoration: BoxDecoration(
                            color: isDark ? TawirTheme.surfaceDark : TawirTheme.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: isDark ? TawirTheme.borderDark : TawirTheme.border, width: 1.5),
                          ),
                          child: IconButton(
                            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              Icons.tune_rounded,
                              color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                              size: 19,
                            ),
                            onPressed: () => showDevInspectorSheet(initialTab: 1),
                            tooltip: "Sampling Config (Temp, P-token, Tokens)",
                          ),
                        ),
                        const SizedBox(width: 8),
                        
                        Container(
                          decoration: BoxDecoration(
                            color: isDark ? TawirTheme.surfaceDark : TawirTheme.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: isDark ? TawirTheme.borderDark : TawirTheme.border, width: 1.5),
                          ),
                          child: IconButton(
                            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                              color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                              size: 19,
                            ),
                            onPressed: () {
                              appThemeModeNotifier.value = isDark ? ThemeMode.light : ThemeMode.dark;
                            },
                            tooltip: isDark ? "I-switch ed Light Mode" : "I-switch ed Dark Mode",
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          decoration: BoxDecoration(
                            color: isDark ? TawirTheme.surfaceDark : TawirTheme.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: isDark ? TawirTheme.borderDark : TawirTheme.border, width: 1.5),
                          ),
                          child: IconButton(
                            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                            padding: EdgeInsets.zero,
                            icon: Icon(Icons.add_comment_rounded, color: isDark ? TawirTheme.inkDark : TawirTheme.ink, size: 19),
                            onPressed: () {
                              _cancelActiveRequest();
                              setState(() {
                                messages = [];
                                if (currentSessionId != null) {
                                  _sessionStorage[currentSessionId!] = [];
                                }
                              });
                            },
                            tooltip: "Balon Tongtongan (New chat)",
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: messages.isEmpty && !_showTypingRow
                      ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 40),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Signature TAWIR Monochrome Dialogue Emblem (Hero)
                          // Transparent without local gradient, responsive width (135–175px)
                          Image.asset(
                            'assets/images/tawir_logo_monochrome.png',
                            width: MediaQuery.of(context).size.width < 600 ? 135 : 175,
                            fit: BoxFit.contain,
                            color: isDark ? const Color(0xFFF3F4FA) : const Color(0xFF14142B),
                            colorBlendMode: BlendMode.srcIn,
                          ),
                          const SizedBox(height: 24),

                          // Hero Heading (Sentence case, responsive typography)
                          Text(
                            (lingayenNow().hour >= 18 || lingayenNow().hour < 5)
                                ? "Masantos ya labi!"
                                : "Masantos ya agew!",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: isDark ? TawirTheme.inkDark : TawirTheme.ink,
                              fontSize: MediaQuery.of(context).size.width < 600 ? 28 : 40,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.6,
                            ),
                          ),
                          const SizedBox(height: 10),

                          // Subtitle (Responsive, WCAG AA compliant)
                          Text(
                            "Antoy labay mon itepet natan?",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: isDark ? TawirTheme.inkMutedDark : TawirTheme.inkMuted,
                              fontSize: MediaQuery.of(context).size.width < 600 ? 15 : 18,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                          const SizedBox(height: 36),

                          // Gemini-style centered chat text field for the first prompt
                          _buildChatInputBar(isDark, isCentered: true, key: const ValueKey('center_chat_input')),
                          const SizedBox(height: 18),
                          StarterQuestions(isDark: isDark, onPick: sendMessage),
                        ],
                      ),
                    ),
                  )
                      : ListView.builder(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                    itemCount: messages.length + (_showTypingRow ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == messages.length && _showTypingRow) {
                        return AnimatedSwitcher(
                          duration: const Duration(milliseconds: 320),
                          switchInCurve: Curves.easeIn,
                          switchOutCurve: Curves.easeOut,
                          layoutBuilder: (currentChild, previousChildren) => Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              ...previousChildren,
                              ?currentChild,
                            ],
                          ),
                          child: _buildLoadingRow(
                            isDark,
                            key: ValueKey('loading_row_$index'),
                          ),
                        );
                      }

                      final msg = messages[index];
                      final isUser = msg["role"] == "user";
                      final isLatestAssistant = !isUser && index == messages.length - 1;
                      final bubbleWidget = _buildChatMessageItem(msg, index, isDark);

                      if (isLatestAssistant) {
                        return AnimatedSwitcher(
                          duration: const Duration(milliseconds: 320),
                          switchInCurve: Curves.easeIn,
                          switchOutCurve: Curves.easeOut,
                          layoutBuilder: (currentChild, previousChildren) => Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              ...previousChildren,
                              ?currentChild,
                            ],
                          ),
                          child: KeyedSubtree(
                            key: ValueKey('assistant_bubble_$index'),
                            child: bubbleWidget,
                          ),
                        );
                      }

                      return bubbleWidget;
                    },
                  ),
                ),

                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) {
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0.0, 0.35),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    );
                  },
                  child: (messages.isEmpty && !_showTypingRow)
                      ? const SizedBox.shrink(key: ValueKey('empty_bottom_dock'))
                      : _buildChatInputBar(isDark, isCentered: false, key: const ValueKey('docked_bottom_dock')),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10, top: 4, left: 16, right: 16),
                  child: Text(
                    "Tawir is being trained constantly, it can make mistakes.",
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: isDark ? TawirTheme.inkMutedDark : TawirTheme.inkMuted,
                      fontFamily: 'Poppins',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DevTerminalSheet extends StatefulWidget {
  final int initialTab;
  final bool isDark;
  final Map<String, String> currentConfig;
  final List<Map<String, String>> messages;
  final String? lastUserMsg;
  final Map<String, dynamic> lastAssistantMsg;
  final bool isTyping;
  final double devTemperature;
  final double devTopP;
  final double devMinP;
  final double devRepeatPenalty;
  final double devFrequencyPenalty;
  final int devMaxTokens;
  final int? devSeed;
  final void Function({
    double? temperature,
    double? topP,
    double? minP,
    double? repeatPenalty,
    double? frequencyPenalty,
    int? maxTokens,
    int? seed,
    bool clearSeed,
  }) onUpdateDevParams;
  final List<DevTerminalLog> logs;
  final VoidCallback onClearLogs;
  final Future<void> Function() onPingHealth;
  final VoidCallback onCopyLogs;

  const _DevTerminalSheet({
    this.initialTab = 0,
    required this.isDark,
    required this.currentConfig,
    required this.messages,
    required this.lastUserMsg,
    required this.lastAssistantMsg,
    required this.isTyping,
    required this.devTemperature,
    required this.devTopP,
    required this.devMinP,
    required this.devRepeatPenalty,
    required this.devFrequencyPenalty,
    required this.devMaxTokens,
    required this.devSeed,
    required this.onUpdateDevParams,
    required this.logs,
    required this.onClearLogs,
    required this.onPingHealth,
    required this.onCopyLogs,
  });

  @override
  State<_DevTerminalSheet> createState() => _DevTerminalSheetState();
}

class _DevTerminalSheetState extends State<_DevTerminalSheet> {
  int _tabIndex = 0; // 0 = Live Terminal, 1 = System Inspector
  String _filter = "ALL";
  final ScrollController _scrollCtrl = ScrollController();
  bool _autoScroll = true;

  late double _temp;
  late double _topP;
  late double _minP;
  late double _repeatPenalty;
  late int _maxTokens;
  late int? _seed;
  bool _showParamGuide = true;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab;
    _temp = widget.devTemperature;
    _topP = widget.devTopP;
    _minP = widget.devMinP;
    _repeatPenalty = widget.devRepeatPenalty;
    _maxTokens = widget.devMaxTokens;
    _seed = widget.devSeed;
  }

  @override
  void didUpdateWidget(covariant _DevTerminalSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.logs.length != oldWidget.logs.length) {
      _scrollToBottom();
    }
    if (widget.devTemperature != oldWidget.devTemperature) _temp = widget.devTemperature;
    if (widget.devTopP != oldWidget.devTopP) _topP = widget.devTopP;
    if (widget.devMinP != oldWidget.devMinP) _minP = widget.devMinP;
    if (widget.devRepeatPenalty != oldWidget.devRepeatPenalty) _repeatPenalty = widget.devRepeatPenalty;
    if (widget.devMaxTokens != oldWidget.devMaxTokens) _maxTokens = widget.devMaxTokens;
    if (widget.devSeed != oldWidget.devSeed) _seed = widget.devSeed;
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (_autoScroll && _scrollCtrl.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollCtrl.hasClients) {
          _scrollCtrl.animateTo(
            _scrollCtrl.position.maxScrollExtent,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  Color _levelColor(DevLogLevel level) {
    switch (level) {
      case DevLogLevel.sys:
        return const Color(0xFF94A3B8); // Slate
      case DevLogLevel.req:
        return const Color(0xFF38BDF8); // Sky blue
      case DevLogLevel.res:
        return const Color(0xFF34D399); // Emerald
      case DevLogLevel.sse:
        return const Color(0xFFA78BFA); // Violet
      case DevLogLevel.done:
        return const Color(0xFF4ADE80); // Bright green
      case DevLogLevel.err:
        return const Color(0xFFF87171); // Red
    }
  }

  Color _levelBgColor(DevLogLevel level) {
    return _levelColor(level).withValues(alpha: 0.16);
  }

  List<DevTerminalLog> get _filteredLogs {
    if (_filter == "ALL") return widget.logs;
    if (_filter == "REQ/RES") {
      return widget.logs
          .where((l) => l.level == DevLogLevel.req || l.level == DevLogLevel.res)
          .toList();
    }
    if (_filter == "SSE") {
      return widget.logs
          .where((l) => l.level == DevLogLevel.sse || l.level == DevLogLevel.done)
          .toList();
    }
    if (_filter == "ERR") {
      return widget.logs.where((l) => l.level == DevLogLevel.err).toList();
    }
    return widget.logs;
  }



  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
        maxWidth: 780,
      ),
      margin: EdgeInsets.only(
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF080D1A),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border.all(
          color: const Color(0xFF1E293B),
          width: 1.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 36,
            offset: Offset(0, -6),
          ),
        ],
      ),
      child: Column(
        children: [
          // 1. Terminal Window Header (Unix / macOS Style)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              color: Color(0xFF0F172A),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              border: Border(bottom: BorderSide(color: Color(0xFF1E293B))),
            ),
            child: Row(
              children: [
                // Terminal Title
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: TawirTheme.teal700.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: TawirTheme.teal700.withValues(alpha: 0.4)),
                  ),
                  child: const Text(
                    "DEV",
                    style: TextStyle(
                      color: Color(0xFF2DD4BF),
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    "Terminal Monitor",
                    style: TextStyle(
                      color: Color(0xFFE2E8F0),
                      fontSize: 13,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // Active Parameter Badge (Interactive Tap to jump to Parameters tab)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => setState(() => _tabIndex = 1),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: _tabIndex == 1
                            ? const Color(0xFF0369A1).withValues(alpha: 0.35)
                            : const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _tabIndex == 1 ? const Color(0xFF38BDF8) : const Color(0xFF334155),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.tune_rounded, size: 11, color: Color(0xFF38BDF8)),
                          const SizedBox(width: 4),
                          Text(
                            "T: ${_temp.toStringAsFixed(2)} · P: ${_topP.toStringAsFixed(2)} · min_p: ${_minP.toStringAsFixed(2)}",
                            style: const TextStyle(
                              color: Color(0xFF38BDF8),
                              fontSize: 9.5,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            _tabIndex == 1 ? Icons.check_circle_rounded : Icons.edit_rounded,
                            size: 10,
                            color: const Color(0xFF7DD3FC),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Active State Badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: widget.isTyping
                        ? const Color(0xFF0284C7).withValues(alpha: 0.2)
                        : const Color(0xFF10B981).withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: widget.isTyping ? const Color(0xFF38BDF8) : const Color(0xFF34D399),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: widget.isTyping ? const Color(0xFF38BDF8) : const Color(0xFF34D399),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        widget.isTyping ? "STREAMING" : "ONLINE",
                        style: TextStyle(
                          color: widget.isTyping ? const Color(0xFF38BDF8) : const Color(0xFF34D399),
                          fontSize: 10,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  color: const Color(0xFF94A3B8),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),

          // 2. Tab Navigation
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFF0B1120),
              border: Border(bottom: BorderSide(color: Color(0xFF1E293B))),
            ),
            child: Row(
              children: [
                _buildTabButton(
                  title: ">_ Terminal Console (${widget.logs.length})",
                  isSelected: _tabIndex == 0,
                  onTap: () => setState(() => _tabIndex = 0),
                ),
                const SizedBox(width: 8),
                _buildTabButton(
                  title: "🎛️ Parameters & Pipeline (T, P)",
                  isSelected: _tabIndex == 1,
                  onTap: () => setState(() => _tabIndex = 1),
                ),
                const Spacer(),
                if (_tabIndex == 0) ...[
                  IconButton(
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    tooltip: "Copy all logs",
                    color: const Color(0xFF94A3B8),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    onPressed: widget.onCopyLogs,
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    tooltip: "Clear console",
                    color: const Color(0xFF94A3B8),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    onPressed: widget.onClearLogs,
                  ),
                ],
              ],
            ),
          ),

          // 3. Tab Body
          Expanded(
            child: _tabIndex == 0 ? _buildTerminalView() : _buildInspectorView(),
          ),
        ],
      ),
    );
  }

  Widget _buildTabButton({
    required String title,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF1E293B) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? const Color(0xFF38BDF8).withValues(alpha: 0.4) : Colors.transparent,
          ),
        ),
        child: Text(
          title,
          style: TextStyle(
            color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
            fontSize: 12,
            fontFamily: 'monospace',
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildTerminalView() {
    final logs = _filteredLogs;

    return Column(
      children: [
        // Filter pills strip
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: const BoxDecoration(
            color: Color(0xFF070B14),
            border: Border(bottom: BorderSide(color: Color(0xFF131D31))),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildFilterChip("ALL"),
                _buildFilterChip("REQ/RES"),
                _buildFilterChip("SSE"),
                _buildFilterChip("ERR"),
                const SizedBox(width: 12),
                InkWell(
                  onTap: () => setState(() => _autoScroll = !_autoScroll),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _autoScroll ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                          size: 14,
                          color: _autoScroll ? const Color(0xFF38BDF8) : const Color(0xFF64748B),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          "Auto-scroll",
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: _autoScroll ? const Color(0xFFE2E8F0) : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Console Log Stream
        Expanded(
          child: Container(
            color: const Color(0xFF040711),
            child: logs.isEmpty
                ? Center(
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.terminal_rounded, size: 40, color: Color(0xFF334155)),
                            const SizedBox(height: 12),
                            const Text(
                              "TAWIR Request & Pipeline Monitor",
                              style: TextStyle(
                                color: Color(0xFF94A3B8),
                                fontSize: 13,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              "Listening for HTTP queries and SSE token streams.\nSend a message in the chat to see real-time pipeline telemetry.",
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Color(0xFF64748B),
                                fontSize: 11,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    itemCount: logs.length,
                    itemBuilder: (context, index) {
                      final item = logs[index];
                      final ts =
                          "${item.time.hour.toString().padLeft(2, '0')}:${item.time.minute.toString().padLeft(2, '0')}:${item.time.second.toString().padLeft(2, '0')}.${item.time.millisecond.toString().padLeft(3, '0')}";
                      final tagColor = _levelColor(item.level);

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ts,
                                  style: const TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: _levelBgColor(item.level),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: tagColor.withValues(alpha: 0.4), width: 0.8),
                                  ),
                                  child: Text(
                                    item.levelTag,
                                    style: TextStyle(
                                      color: tagColor,
                                      fontSize: 10,
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: SelectableText(
                                    item.message,
                                    style: TextStyle(
                                      color: item.level == DevLogLevel.err
                                          ? const Color(0xFFFCA5A5)
                                          : const Color(0xFFE2E8F0),
                                      fontSize: 11.5,
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (item.detail != null) ...[
                              Padding(
                                padding: const EdgeInsets.only(left: 80, top: 2, bottom: 2),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F172A).withValues(alpha: 0.7),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: const Color(0xFF1E293B)),
                                  ),
                                  child: SelectableText(
                                    "└─ ${item.detail!}",
                                    style: const TextStyle(
                                      color: Color(0xFF94A3B8),
                                      fontSize: 10.5,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ),


      ],
    );
  }

  Widget _buildFilterChip(String label) {
    final isSelected = _filter == label;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        onTap: () => setState(() => _filter = label),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF0284C7).withValues(alpha: 0.25) : const Color(0xFF131D31),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF1E293B),
              width: 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
              fontSize: 10,
              fontFamily: 'monospace',
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickSwitchChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF0284C7).withValues(alpha: 0.3) : const Color(0xFF131D31),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF1E293B),
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
            fontSize: 10,
            fontFamily: 'monospace',
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildInspectorView() {
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        _buildSection(
          title: "1. Connection & Endpoints",
          icon: Icons.lan_rounded,
          items: [
            _buildRow("Server Root", widget.currentConfig["serverUrl"] ?? "Unknown"),
            _buildRow("Chat Endpoint", resolveEndpoint(widget.currentConfig["serverUrl"] ?? "")),
            _buildRow("Streaming Endpoint", resolveAgentEndpoint(widget.currentConfig["serverUrl"] ?? "")),
            _buildRow(
              "Active State",
              widget.isTyping ? "Streaming Response..." : "Idle / Ready",
              valueColor: widget.isTyping ? const Color(0xFF0284C7) : const Color(0xFF10B981),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _buildSection(
          title: "2. Prompt & Context",
          icon: Icons.chat_bubble_outline_rounded,
          items: [
            _buildRow("Context Turns", "${widget.messages.length} messages"),
            _buildRow("Last User Prompt", widget.lastUserMsg ?? "(No message sent yet)"),
            _buildRow("System Prompt", "Added by the server (the system line used in training)"),
          ],
        ),
        const SizedBox(height: 14),
        _buildSection(
          title: "3. Model Parameters & Sampling Tuning",
          icon: Icons.tune_rounded,
          items: [
            _buildRow("Target Model", widget.currentConfig["model"] ?? kDefaultModelName),
            _buildRow("Streaming", "Enabled (SSE Token Delivery)"),
            const SizedBox(height: 12),
            const Divider(color: Color(0xFF1E293B), height: 1),
            const SizedBox(height: 12),

            // Sampling guide
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF131D31),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF1E293B)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.auto_awesome_rounded, size: 14, color: Color(0xFF38BDF8)),
                      const SizedBox(width: 6),
                      const Text(
                        "Sampling Settings",
                        style: TextStyle(
                          color: Color(0xFFE2E8F0),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () => setState(() => _showParamGuide = !_showParamGuide),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _showParamGuide ? Icons.expand_less_rounded : Icons.info_outline_rounded,
                                size: 13,
                                color: const Color(0xFF38BDF8),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _showParamGuide ? "Hide Guide" : "Guide & Info",
                                style: const TextStyle(
                                  color: Color(0xFF38BDF8),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_showParamGuide) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0B132B).withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF0284C7).withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: const [
                        Icon(Icons.menu_book_rounded, size: 14, color: Color(0xFF38BDF8)),
                        SizedBox(width: 6),
                        Text(
                          "Variable Reference & Suggested Values for Pangasinan",
                          style: TextStyle(
                            color: Color(0xFF38BDF8),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _buildGuideItem(
                      param: "Temperature",
                      range: "0.00 – 1.50",
                      suggested: "0.10 – 0.30",
                      desc: "Controls randomness vs determinism. For factual questions (like PSU campuses), use 0.10–0.20 to prevent fabricating non-existent programs. For casual chat, 0.30 is fluent. Avoid >0.80 as Tagalog/English bleed increases sharply.",
                    ),
                    const SizedBox(height: 8),
                    _buildGuideItem(
                      param: "Top-P (Nucleus)",
                      range: "0.05 – 1.00",
                      suggested: "0.90 – 0.95",
                      desc: "Restricts token candidates to the top cumulative probability. 0.90 cuts off improbable morphological word-forms. 1.00 disables nucleus filtering.",
                    ),
                    const SizedBox(height: 8),
                    _buildGuideItem(
                      param: "Repeat Penalty",
                      range: "1.00 – 2.00",
                      suggested: "1.15",
                      desc: "Crucial for Pangasinan. Prevents cyclic loops of common ligature particles ('ya', 'et', 'tan'). 1.15 is ideal; 1.00 risks looping, while >1.35 can distort natural repetitive grammar.",
                    ),
                    const SizedBox(height: 8),
                    _buildGuideItem(
                      param: "Max Tokens",
                      range: "16 – 2048",
                      suggested: "1024 (default) / 512 (shorter)",
                      desc: "Caps generated length; the model stops on its own when the answer is done. 17.7% of training answers are longer than 511 tokens, so 512 cuts some answers off mid-sentence. 1024 fits about 99%.",
                    ),
                    const SizedBox(height: 8),
                    _buildGuideItem(
                      param: "Seed",
                      range: "Integer / Null",
                      suggested: "Seed 42 (benchmark) / Random",
                      desc: "Fixes the random generator seed. With a fixed seed, you can run the same question at different temperatures to see the exact effect of sampling.",
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            // Temperature Slider & Presets
            _buildParameterSlider(
              label: "Temperature (Randomness / Creativity)",
              value: _temp,
              displayValue: _temp.toStringAsFixed(2),
              subtext: _temp <= 0.05
                  ? "Deterministic / Pure Facts (Zero randomness)"
                  : _temp <= 0.25
                      ? "Strict / Low Bleed (Ideal for exact translation)"
                      : _temp <= 0.45
                          ? "Balanced / Default Tawir (Fluent Pangasinan)"
                          : _temp <= 0.75
                              ? "Creative / Conversational Variety"
                              : "Experimental / High Diversity (Watch for language bleed)",
              min: 0.0,
              max: 1.5,
              divisions: 30,
              onChanged: (v) {
                final rounded = (v * 20).round() / 20;
                setState(() => _temp = rounded);
                widget.onUpdateDevParams(temperature: rounded);
              },
              presets: [
                _buildQuickSwitchChip(
                  label: "0.0 (Greedy)",
                  isSelected: (_temp - 0.0).abs() < 0.01,
                  onTap: () {
                    setState(() => _temp = 0.0);
                    widget.onUpdateDevParams(temperature: 0.0);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "0.10 (default)",
                  isSelected: (_temp - 0.10).abs() < 0.01,
                  onTap: () {
                    setState(() => _temp = 0.10);
                    widget.onUpdateDevParams(temperature: 0.10);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "0.2 (Strict)",
                  isSelected: (_temp - 0.2).abs() < 0.01,
                  onTap: () {
                    setState(() => _temp = 0.2);
                    widget.onUpdateDevParams(temperature: 0.2);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "0.30 (Balanced)",
                  isSelected: (_temp - 0.30).abs() < 0.01,
                  onTap: () {
                    setState(() => _temp = 0.30);
                    widget.onUpdateDevParams(temperature: 0.30);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "0.7 (Creative)",
                  isSelected: (_temp - 0.7).abs() < 0.01,
                  onTap: () {
                    setState(() => _temp = 0.7);
                    widget.onUpdateDevParams(temperature: 0.7);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "1.0 (Diverse)",
                  isSelected: (_temp - 1.0).abs() < 0.01,
                  onTap: () {
                    setState(() => _temp = 1.0);
                    widget.onUpdateDevParams(temperature: 1.0);
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Top-P (Nucleus Sampling)
            _buildParameterSlider(
              label: "Top-P (Nucleus Sampling Threshold)",
              value: _topP,
              displayValue: _topP.toStringAsFixed(2),
              subtext: _topP >= 0.95
                  ? "Standard sampling window (Broad vocabulary)"
                  : "Tightened probability cutoff (Discards unlikely words)",
              min: 0.1,
              max: 1.0,
              divisions: 18,
              onChanged: (v) {
                final rounded = (v * 20).round() / 20;
                setState(() => _topP = rounded);
                widget.onUpdateDevParams(topP: rounded);
              },
              presets: [
                _buildQuickSwitchChip(
                  label: "0.80",
                  isSelected: (_topP - 0.80).abs() < 0.01,
                  onTap: () {
                    setState(() => _topP = 0.80);
                    widget.onUpdateDevParams(topP: 0.80);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "0.85 (default)",
                  isSelected: (_topP - 0.85).abs() < 0.01,
                  onTap: () {
                    setState(() => _topP = 0.85);
                    widget.onUpdateDevParams(topP: 0.85);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "0.90",
                  isSelected: (_topP - 0.90).abs() < 0.01,
                  onTap: () {
                    setState(() => _topP = 0.90);
                    widget.onUpdateDevParams(topP: 0.90);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "0.95 (Balanced)",
                  isSelected: (_topP - 0.95).abs() < 0.01,
                  onTap: () {
                    setState(() => _topP = 0.95);
                    widget.onUpdateDevParams(topP: 0.95);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "1.00 (Off)",
                  isSelected: (_topP - 1.00).abs() < 0.01,
                  onTap: () {
                    setState(() => _topP = 1.00);
                    widget.onUpdateDevParams(topP: 1.00);
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Repeat Penalty
            _buildParameterSlider(
              label: "Repeat Penalty (Token Loop Prevention)",
              value: _repeatPenalty,
              displayValue: _repeatPenalty.toStringAsFixed(2),
              subtext: _repeatPenalty <= 1.02
                  ? "No repetition penalty"
                  : _repeatPenalty <= 1.20
                      ? "Balanced (Avoids repeating particles 'ya', 'et', 'tan')"
                      : "Strong penalty (Stops cyclic loops)",
              min: 1.0,
              max: 1.8,
              divisions: 16,
              onChanged: (v) {
                final rounded = (v * 20).round() / 20;
                setState(() => _repeatPenalty = rounded);
                widget.onUpdateDevParams(repeatPenalty: rounded);
              },
              presets: [
                _buildQuickSwitchChip(
                  label: "1.00 (Off)",
                  isSelected: (_repeatPenalty - 1.00).abs() < 0.01,
                  onTap: () {
                    setState(() => _repeatPenalty = 1.00);
                    widget.onUpdateDevParams(repeatPenalty: 1.00);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "1.03 (default)",
                  isSelected: (_repeatPenalty - 1.03).abs() < 0.01,
                  onTap: () {
                    setState(() => _repeatPenalty = 1.03);
                    widget.onUpdateDevParams(repeatPenalty: 1.03);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "1.15 (Balanced)",
                  isSelected: (_repeatPenalty - 1.15).abs() < 0.01,
                  onTap: () {
                    setState(() => _repeatPenalty = 1.15);
                    widget.onUpdateDevParams(repeatPenalty: 1.15);
                  },
                ),
                _buildQuickSwitchChip(
                  label: "1.30 (Strong)",
                  isSelected: (_repeatPenalty - 1.30).abs() < 0.01,
                  onTap: () {
                    setState(() => _repeatPenalty = 1.30);
                    widget.onUpdateDevParams(repeatPenalty: 1.30);
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Max Tokens Selector
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(
                  width: 140,
                  child: Text(
                    "Max New Tokens",
                    style: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final tok in [128, 256, 512, 1024])
                        _buildQuickSwitchChip(
                          label: tok == kDefaultMaxTokens ? "$tok (default)" : "$tok",
                          isSelected: _maxTokens == tok,
                          onTap: () {
                            setState(() => _maxTokens = tok);
                            widget.onUpdateDevParams(maxTokens: tok);
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Reproducible Seed Selector
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(
                  width: 140,
                  child: Text(
                    "Reproducibility Seed",
                    style: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _buildQuickSwitchChip(
                        label: "🎯 Seed 42 (Benchmarking - Default)",
                        isSelected: _seed == 42,
                        onTap: () {
                          setState(() => _seed = 42);
                          widget.onUpdateDevParams(seed: 42);
                        },
                      ),
                      _buildQuickSwitchChip(
                        label: "🎲 Random",
                        isSelected: _seed == null,
                        onTap: () {
                          setState(() => _seed = null);
                          widget.onUpdateDevParams(clearSeed: true);
                        },
                      ),
                      _buildQuickSwitchChip(
                        label: "🎯 Seed 123",
                        isSelected: _seed == 123,
                        onTap: () {
                          setState(() => _seed = 123);
                          widget.onUpdateDevParams(seed: 123);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Reset Parameters Button
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    _temp = kDefaultTemperature;
                    _topP = kDefaultTopP;
                    _minP = kDefaultMinP;
                    _repeatPenalty = kDefaultRepeatPenalty;
                    _maxTokens = kDefaultMaxTokens;
                    _seed = kDefaultSeed;
                  });
                  widget.onUpdateDevParams(
                    temperature: kDefaultTemperature,
                    topP: kDefaultTopP,
                    minP: kDefaultMinP,
                    repeatPenalty: kDefaultRepeatPenalty,
                    frequencyPenalty: kDefaultFrequencyPenalty,
                    maxTokens: kDefaultMaxTokens,
                    seed: kDefaultSeed,
                  );
                },
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  foregroundColor: const Color(0xFF94A3B8),
                  side: const BorderSide(color: Color(0xFF1E293B)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.restart_alt_rounded, size: 14, color: Color(0xFF38BDF8)),
                label: Text(
                  "Reset to the backend's settings ($kDefaultTemperature · $kDefaultTopP · "
                  "$kDefaultRepeatPenalty · $kDefaultMaxTokens · Seed $kDefaultSeed)",
                  style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: Color(0xFFE2E8F0),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _buildSection(
          title: "4. Last Response",
          icon: Icons.memory_rounded,
          items: [
            _buildRow("State", widget.isTyping ? "Generating..." : "Ready"),
            _buildRow(
              "Response Status",
              (widget.lastAssistantMsg["error"] == "1") ? "Error encountered" : "Normal completion",
              valueColor: (widget.lastAssistantMsg["error"] == "1") ? Colors.redAccent : const Color(0xFF10B981),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSection({
    required String title,
    required IconData icon,
    required List<Widget> items,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF1E293B)),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: const Color(0xFF38BDF8)),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...items,
        ],
      ),
    );
  }

  Widget _buildRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(
              label,
              style: const TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                color: valueColor ?? const Color(0xFFF1F5F9),
                fontSize: 11.5,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildParameterSlider({
    required String label,
    required double value,
    required String displayValue,
    required String subtext,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required List<Widget> presets,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: Color(0xFFE2E8F0),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF0284C7).withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF38BDF8), width: 1),
              ),
              child: Text(
                displayValue,
                style: const TextStyle(
                  color: Color(0xFF38BDF8),
                  fontSize: 11,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          subtext,
          style: const TextStyle(
            color: Color(0xFF64748B),
            fontSize: 10.5,
            fontStyle: FontStyle.italic,
            fontFamily: 'Poppins',
          ),
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: const Color(0xFF38BDF8),
            inactiveTrackColor: const Color(0xFF1E293B),
            thumbColor: const Color(0xFF00F2FE),
            overlayColor: const Color(0xFF00F2FE).withValues(alpha: 0.15),
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: presets,
        ),
      ],
    );
  }

  Widget _buildGuideItem({
    required String param,
    required String range,
    required String suggested,
    required String desc,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              param,
              style: const TextStyle(
                color: Color(0xFFF1F5F9),
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                "Rec: $suggested",
                style: const TextStyle(
                  color: Color(0xFF38BDF8),
                  fontSize: 9.5,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              "(range $range)",
              style: const TextStyle(
                color: Color(0xFF64748B),
                fontSize: 9.5,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          desc,
          style: const TextStyle(
            color: Color(0xFF94A3B8),
            fontSize: 10,
            height: 1.3,
          ),
        ),
      ],
    );
  }
}
