import 'dart:async';
import 'dart:convert';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

const navy = Color(0xFFF3F7FF);
const deepBlue = Color(0xFF2D75D7);
const electricBlue = Color(0xFF1769D2);
const panelBlue = Color(0xFFFFFFFF);

String? startupError;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Render the first Flutter frame before initializing Supabase. Waiting for
  // plugin/storage initialization inside main() can leave Android showing a
  // blank launch window and makes startup failures much harder to diagnose.
  runApp(const NexusCraftBootstrap());
}

bool get hasSupabase => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

class NexusCraftBootstrap extends StatefulWidget {
  const NexusCraftBootstrap({super.key});

  @override
  State<NexusCraftBootstrap> createState() => _NexusCraftBootstrapState();
}

class _NexusCraftBootstrapState extends State<NexusCraftBootstrap> {
  bool initialized = false;

  @override
  void initState() {
    super.initState();
    _initializeServices();
  }

  Future<void> _initializeServices() async {
    if (hasSupabase) {
      try {
        await Supabase.initialize(
          url: supabaseUrl,
          // ignore: deprecated_member_use
          anonKey: supabaseAnonKey,
          authOptions: const FlutterAuthClientOptions(
            authFlowType: AuthFlowType.pkce,
            detectSessionInUri: true,
          ),
        ).timeout(const Duration(seconds: 20));
      } catch (error, stackTrace) {
        startupError = 'راه‌اندازی سرویس ورود ناموفق بود. اتصال اینترنت و تنظیمات سرویس را بررسی کن.';
        debugPrint('Nexus Craft Supabase initialization failed: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    }

    if (mounted) setState(() => initialized = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!initialized) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Color(0xFFF3F7FF),
          body: SafeArea(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.hub_rounded, size: 58, color: Color(0xFF1769D2)),
                  SizedBox(height: 18),
                  Text('NEXUS CRAFT', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                  SizedBox(height: 18),
                  SizedBox(width: 150, child: LinearProgressIndicator()),
                  SizedBox(height: 12),
                  Text('در حال آماده‌سازی برنامه...', style: TextStyle(color: Color(0xFF536782))),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return const NexusCraftApp();
  }
}

// All app API calls share one refresh operation. This prevents several pages
// from racing the same single-use Supabase refresh token during app startup.
Future<Session?>? _sessionRefreshFuture;

Future<Session?> _freshSession({bool forceRefresh = false}) async {
  final auth = Supabase.instance.client.auth;
  final current = auth.currentSession;
  if (current == null) return null;

  final expiresAt = current.expiresAt;
  final refreshSoon = expiresAt == null ||
      expiresAt <= (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 90;
  if (!forceRefresh && !refreshSoon) return current;

  try {
    _sessionRefreshFuture ??= auth
        .refreshSession()
        .then((response) => response.session)
        .whenComplete(() => _sessionRefreshFuture = null);
    return await _sessionRefreshFuture;
  } catch (error, stackTrace) {
    debugPrint('Nexus Craft session refresh failed: $error');
    debugPrintStack(stackTrace: stackTrace);
    return null;
  }
}

class NexusCraftApp extends StatelessWidget {
  const NexusCraftApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Nexus Craft Controller',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.light,
      scaffoldBackgroundColor: navy,
      colorScheme: ColorScheme.fromSeed(seedColor: electricBlue, brightness: Brightness.light, surface: panelBlue),
      useMaterial3: true,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Color(0xFFD4E2F5))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Color(0xFFD4E2F5))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: electricBlue, width: 1.6)),
      ),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        backgroundColor: electricBlue, foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
        foregroundColor: electricBlue, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        side: const BorderSide(color: Color(0xFFB8D1F2)),
      )),
      navigationBarTheme: NavigationBarThemeData(
        height: 68, backgroundColor: Colors.white, indicatorColor: electricBlue.withValues(alpha: .14),
        labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
          fontSize: 11, fontWeight: states.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? electricBlue : const Color(0xFF71829A),
        )),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating, backgroundColor: const Color(0xFF102A4C),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    home: const AuthGate(),
  );
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) {
    if (startupError != null) return StartupErrorScreen(message: startupError!);
    if (!hasSupabase) return const SetupNotice();
    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) => Supabase.instance.client.auth.currentSession == null
          ? const AuthPage()
          : const HomeShell(),
    );
  }
}

class StartupErrorScreen extends StatelessWidget {
  final String message;
  const StartupErrorScreen({super.key, required this.message});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: GlassPanel(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_rounded, size: 52, color: Colors.orange),
                const SizedBox(height: 16),
                const Text('NEXUS CRAFT', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900)),
                const SizedBox(height: 12),
                const Text('برنامه اجرا شد، اما اتصال اولیه برقرار نشد.', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF40536F), height: 1.5)),
                const SizedBox(height: 18),
                const Text('برنامه را ببند و پس از بررسی اینترنت دوباره باز کن.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class SetupNotice extends StatelessWidget {
  const SetupNotice({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(child: Padding(padding: EdgeInsets.all(28), child: GlassPanel(child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.hub_rounded, size: 54, color: electricBlue),
        SizedBox(height: 16),
        Text('NEXUS CRAFT', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
        SizedBox(height: 8),
        Text('اتصال به سرویس احراز هویت تنظیم نشده است.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF40536F))),
        SizedBox(height: 22),
        Text('', style: TextStyle(color: Color(0xFF64748B), fontSize: 11, letterSpacing: 1.1)),
      ],
    )))),
  );
}

class AnimatedBrandMark extends StatefulWidget {
  final double size;
  const AnimatedBrandMark({super.key, this.size = 56});
  @override
  State<AnimatedBrandMark> createState() => _AnimatedBrandMarkState();
}

class _AnimatedBrandMarkState extends State<AnimatedBrandMark> with SingleTickerProviderStateMixin {
  late final AnimationController controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat(reverse: true);

  @override
  void dispose() { controller.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, child) => Transform.scale(
      scale: .94 + controller.value * .08,
      child: Container(
        width: widget.size + 16,
        height: widget.size + 16,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: electricBlue.withValues(alpha: .08 + controller.value * .08),
          boxShadow: [BoxShadow(color: electricBlue.withValues(alpha: .10 + controller.value * .16), blurRadius: 18 + controller.value * 10)],
        ),
        child: Icon(Icons.hub_rounded, size: widget.size, color: electricBlue),
      ),
    ),
  );
}

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool register = false, busy = false, obscure = true;
  String? error;
  String? success;

  Future<void> submit() async {
    if (email.text.trim().isEmpty || password.text.isEmpty) {
      setState(() => error = 'ایمیل و رمز عبور را وارد کن.');
      return;
    }
    setState(() { busy = true; error = null; success = null; });
    try {
      final auth = Supabase.instance.client.auth;
      if (register) {
        final response = await auth.signUp(email: email.text.trim(), password: password.text, emailRedirectTo: 'nexuscraft://login-callback');
        if (mounted && response.user != null) {
          setState(() => success = response.session == null
              ? 'حساب ساخته شد. ایمیلت را بررسی کن و روی لینک تأیید Nexus Craft بزن. پوشه هرزنامه (Spam) را هم بررسی کن.'
              : 'حساب با موفقیت ساخته شد و وارد برنامه شدی.');
        }
      } else {
        await auth.signInWithPassword(email: email.text.trim(), password: password.text);
      }
    } on AuthException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = 'اتصال برقرار نشد. دوباره تلاش کن.');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  void dispose() { email.dispose(); password.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Container(
      decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFDCEBFF), Color(0xFFF7FAFF), Colors.white])),
      child: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(22), child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Center(child: AnimatedBrandMark(size: 58)),
          const SizedBox(height: 12),
          const Text('NEXUS CRAFT', textAlign: TextAlign.center, style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900, letterSpacing: 2)),
          const Text('CONTROLLER', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF9FC7FF), letterSpacing: 4)),
          const SizedBox(height: 28),
          Text(register ? 'ساخت حساب کاربری' : 'خوش برگشتی!', textAlign: TextAlign.right, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          TextField(controller: email, keyboardType: TextInputType.emailAddress, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'ایمیل', prefixIcon: Icon(Icons.email_outlined))),
          const SizedBox(height: 12),
          TextField(controller: password, obscureText: obscure, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: 'رمز عبور', prefixIcon: const Icon(Icons.lock_outline), suffixIcon: IconButton(onPressed: () => setState(() => obscure = !obscure), icon: Icon(obscure ? Icons.visibility : Icons.visibility_off)))),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: Colors.redAccent), textAlign: TextAlign.center)),
          if (success != null) Padding(padding: const EdgeInsets.only(top: 12), child: Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.green.withValues(alpha: .14), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.greenAccent.withValues(alpha: .45))), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.mark_email_read_outlined, color: Colors.greenAccent), const SizedBox(width: 10), Expanded(child: Text(success!, style: const TextStyle(color: Color(0xFF102A4C), height: 1.5)))]))),
          const SizedBox(height: 18),
          FilledButton(onPressed: busy ? null : submit, style: FilledButton.styleFrom(backgroundColor: electricBlue, padding: const EdgeInsets.symmetric(vertical: 16)), child: Text(busy ? 'لطفاً صبر کن...' : register ? 'ثبت‌نام' : 'ورود')),
          TextButton(onPressed: busy ? null : () => setState(() { register = !register; error = null; success = null; }), child: Text(register ? 'حساب داری؟ ورود' : 'حساب نداری؟ ثبت‌نام کن')),
          const Divider(height: 28, color: Color(0xFFD8E2F0)),
          OutlinedButton.icon(
            onPressed: busy ? null : () => Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const HomeShell(isGuest: true))),
            icon: const Icon(Icons.visibility_outlined),
            label: const Text('ورود به‌عنوان مهمان'),
          ),
          const Padding(padding: EdgeInsets.only(top: 9), child: Text('حالت مهمان فقط برای مشاهده بخش‌های عمومی است.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF64748B), fontSize: 12))),
          const Padding(padding: EdgeInsets.only(top: 22), child: Text('', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF64748B), fontSize: 11, letterSpacing: 1.1))),
        ])),
      )))),
    ),
  );
}

class HomeShell extends StatefulWidget {
  final bool isGuest;
  const HomeShell({super.key, this.isGuest = false});
  @override State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int index = 0;
  String role = 'member';

  @override
  void initState() {
    super.initState();
    _loadRole();
  }

  Future<void> _loadRole() async {
    if (widget.isGuest || !hasSupabase) return;
    final session = await _freshSession();
    if (session == null) return;
    try {
      final response = await http.get(
        Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=me'),
        headers: {'apikey': supabaseAnonKey, 'Authorization': 'Bearer ${session.accessToken}'},
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => role = data['role']?.toString() ?? 'member');
    } catch (_) {
      // Fail closed: users without a confirmed backend role remain ordinary members.
    }
  }

  List<Widget> get pages => [
    DashboardPage(isGuest: widget.isGuest),
    const PlayersPage(),
    const SlimefunGuidePage(),
    FriendsPage(isGuest: widget.isGuest),
    MessagesPage(isGuest: widget.isGuest),
    TasksPage(isGuest: widget.isGuest),
    ProfilePage(isGuest: widget.isGuest),
    const SocialLinksPage(),
    if (role != 'member' && !widget.isGuest) ManagementPage(role: role),
  ];

  @override
  Widget build(BuildContext context) {
    final destinations = <NavigationDestination>[
      const NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'خانه'),
      const NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'بازیکنان'),
      const NavigationDestination(icon: Icon(Icons.menu_book_outlined), selectedIcon: Icon(Icons.menu_book), label: 'راهنما'),
      const NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'دوستان'),
      const NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat), label: 'پیام‌ها'),
      const NavigationDestination(icon: Icon(Icons.checklist_outlined), selectedIcon: Icon(Icons.checklist), label: 'تسک‌ها'),
      const NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'پروفایل'),
      const NavigationDestination(icon: Icon(Icons.public_outlined), selectedIcon: Icon(Icons.public), label: 'فضای مجازی'),
      if (role != 'member' && !widget.isGuest)
        const NavigationDestination(icon: Icon(Icons.admin_panel_settings_outlined), selectedIcon: Icon(Icons.admin_panel_settings), label: 'مدیریت'),
    ];
    return Scaffold(
      body: SafeArea(child: IndexedStack(index: index, children: pages)),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (v) => setState(() => index = v),
        destinations: destinations,
      ),
    );
  }
}

class SlimefunGuidePage extends StatefulWidget {
  const SlimefunGuidePage({super.key});
  @override
  State<SlimefunGuidePage> createState() => _SlimefunGuidePageState();
}

class _SlimefunGuidePageState extends State<SlimefunGuidePage> {
  final search = TextEditingController();
  final aiInput = TextEditingController();
  final List<Map<String,String>> aiMessages = [];
  String query = '';
  String? aiError;
  bool aiLoading = false;

  static const guides = <Map<String, String>>[
    {'title': 'شروع کار با Slimefun', 'category': 'شروع', 'body': 'ابتدا کتاب راهنمای Slimefun را از دستورها یا فروشگاه سرور تهیه کن. دستور ساخت هر دستگاه و مواد لازم را از راهنمای همان آیتم بررسی کن؛ دستورها و Recipeها ممکن است با تنظیمات Nexuscraft فرق داشته باشند.'},
    {'title': 'ساخت Home و بازگشت به خانه', 'category': 'دستورها', 'body': 'برای ثبت خانه معمولاً از /sethome و برای بازگشت از /home استفاده می‌شود. اگر دستور در سرور فعال نبود، سطح دسترسی یا نام دقیق دستور را از راهنمای سرور یا کادر راهنمای داخل بازی بپرس.'},
    {'title': 'مزرعه سنگ و Cobblestone', 'category': 'فارم‌ها', 'body': 'یک منبع آب و گدازه را با فاصله و چیدمان امن قرار بده تا سنگ تولید شود. برای خودکارسازی، از ابزارهای جمع‌آوری یا ماشین‌های سازگار با نسخه و قوانین سرور استفاده کن؛ قبل از ساخت، Recipe دستگاه را در راهنمای Slimefun بررسی کن.'},
    {'title': 'مزرعه درخت', 'category': 'فارم‌ها', 'body': 'نهال‌ها را با فاصله مناسب بکار، فضای کافی برای رشد در نظر بگیر و مسیر جمع‌آوری چوب را جدا کن. خودکارسازی کاشت و برداشت به ماشین‌های نصب‌شده و اجازه‌های سرور وابسته است.'},
    {'title': 'مزرعه محصولات کشاورزی', 'category': 'فارم‌ها', 'body': 'زمین کشاورزی را نزدیک آب آماده کن، نور کافی فراهم کن و محصول را با ابزار مجاز برداشت کن. برای طراحی خودکار، ابتدا محدودیت‌های ضد لگ و قوانین فارم سرور را بررسی کن.'},
    {'title': 'مزرعه Mob و تجربه', 'category': 'فارم‌ها', 'body': 'محل اسپاون، نور، فاصله بازیکن و ظرفیت موجودی را بررسی کن. از Mob Generator یا دستگاه‌های مشابه فقط در صورتی استفاده کن که روی سرور نصب و مجاز باشند؛ تولید بیش از حد ممکن است باعث لگ شود.'},
    {'title': 'برق و ماشین‌های Slimefun', 'category': 'Slimefun', 'body': 'ماشین‌های برقی به منبع انرژی، کابل و ورودی/خروجی درست نیاز دارند. نوع انرژی و Recipe دقیق را از آیتم‌گاید همین سرور بررسی کن و دستگاه را ابتدا در مقیاس کوچک آزمایش کن.'},
  ];

  Future<void> askAi() async {
    final question = aiInput.text.trim();
    if (question.isEmpty || aiLoading) return;
    final session = await _freshSession();
    if (session == null) {
      setState(() => aiError = 'برای استفاده از راهنمای هوشمند وارد حساب شو.');
      return;
    }
    setState(() {
      aiMessages.add({'role':'user','content':question});
      aiInput.clear();
      aiLoading = true;
      aiError = null;
    });
    try {
      final historyStart = (aiMessages.length - 8).clamp(0, aiMessages.length).toInt();
      final history = aiMessages.skip(historyStart).toList();
      final response = await http.post(
        Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=ai-chat'),
        headers: {'apikey':supabaseAnonKey,'Authorization':'Bearer ${session.accessToken}','Content-Type':'application/json'},
        body: jsonEncode({'messages':history}),
      ).timeout(const Duration(seconds:35));
      final data = jsonDecode(response.body) as Map<String,dynamic>;
      if (response.statusCode < 200 || response.statusCode >= 300 || data['ok'] != true) {
        final reason = data['error']?.toString() ?? 'پاسخ هوش مصنوعی دریافت نشد.';
        throw Exception(reason);
      }
      if (mounted) setState(() => aiMessages.add({'role':'assistant','content':data['answer']?.toString() ?? 'پاسخی دریافت نشد.'}));
    } catch (error) {
      final code = error.toString().replaceFirst('Exception: ','');
      final friendly = switch (code) {
        'ai_guide_disabled' => 'راهنمای هوشمند هنوز توسط مالک فعال نشده است.',
        'ai_key_not_configured' => 'کلید OpenRouter در پنل مالک تنظیم نشده است.',
        'ai_daily_limit_reached' => 'سقف ۳۰ پرسش روزانه این حساب به پایان رسیده است.',
        'ai_quota_unavailable' => 'سرویس محدودیت مصرف موقتاً در دسترس نیست.',
        'openrouter_unreachable' => 'ارتباط با سرویس هوش مصنوعی برقرار نشد.',
        'ai_key_decryption_failed_reenter_key' => 'کلید ذخیره‌شده قابل خواندن نیست؛ مالک باید کلید را دوباره ذخیره کند.',
        _ => code,
      };
      if (mounted) setState(() => aiError = friendly);
    } finally {
      if (mounted) setState(() => aiLoading = false);
    }
  }

  @override
  void dispose() { search.dispose(); aiInput.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final filtered = guides.where((g) =>
      ('${g['title']} ${g['category']} ${g['body']}').toLowerCase().contains(query.toLowerCase())
    ).toList();
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const Row(children: [
          Icon(Icons.menu_book_rounded, color: electricBlue, size: 30),
          SizedBox(width: 10),
          Expanded(child: Text('راهنمای نکسوس', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold))),
        ]),
        const SizedBox(height: 8),
        const Text('آموزش دستورها، Slimefun و ساخت فارم‌ها', style: TextStyle(color: Color(0xFF40536F))),
        const SizedBox(height: 16),
        TextField(
          controller: search,
          onChanged: (v) => setState(() => query = v),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'جست‌وجو در آموزش‌ها'),
        ),
        const SizedBox(height: 14),
        if (filtered.isEmpty)
          const InfoCard(icon: Icons.search_off, title: 'چیزی پیدا نشد', body: 'عبارت دیگری را جست‌وجو کن.')
        else
          ...filtered.map((g) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GlassPanel(child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 10),
              leading: const Icon(Icons.lightbulb_outline, color: Color(0xFF72E6C1)),
              title: Text(g['title']!, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(g['category']!, style: const TextStyle(color: Color(0xFF9FC7FF))),
              children: [Align(alignment: Alignment.centerRight, child: Text(g['body']!, textAlign: TextAlign.right, style: const TextStyle(height: 1.7, color: Color(0xFF40536F))))],
            )),
          )),
        const SizedBox(height: 12),
        GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Row(children: [
            Icon(Icons.auto_awesome, color: electricBlue, size: 25),
            SizedBox(width: 8),
            Expanded(child: Text('راهنمای هوشمند نکسوس', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18))),
            _TaskTag(text:'AI',color:electricBlue),
          ]),
          const SizedBox(height: 6),
          const Text('پرسش درباره Slimefun، ماشین‌ها، انرژی، کابل‌ها، فارم‌ها و اطلاعات تأییدشده سرور. کلید سرویس فقط روی بک‌اند نگهداری می‌شود.', style: TextStyle(color: Color(0xFF536782),height:1.5,fontSize:12)),
          const SizedBox(height: 10),
          if (aiMessages.isEmpty)
            const SizedBox(height:125,child:Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
              Icon(Icons.forum_outlined,size:32,color:Color(0xFF8DBBFF)),
              SizedBox(height:8),
              Text('سؤالت را از راهنمای نکسوس بپرس',style:TextStyle(fontWeight:FontWeight.w700)),
              Text('پاسخ‌ها با وضعیت ثبت‌شده سرور ترکیب می‌شوند.',style:TextStyle(fontSize:11,color:Color(0xFF536782))),
            ])))
          else
            SizedBox(height:270,child:ListView.builder(
              itemCount:aiMessages.length,
              itemBuilder:(context,index){
                final item = aiMessages[index];
                final mine = item['role'] == 'user';
                return Align(alignment:mine?Alignment.centerLeft:Alignment.centerRight,child:Container(
                  constraints:const BoxConstraints(maxWidth:310),
                  margin:const EdgeInsets.symmetric(vertical:4),
                  padding:const EdgeInsets.all(12),
                  decoration:BoxDecoration(
                    color:mine?const Color(0xFFE7F0FF):const Color(0xFFF3F7FC),
                    borderRadius:BorderRadius.circular(16),
                    border:Border.all(color:mine?const Color(0xFFC5DAFA):const Color(0xFFE1EAF5)),
                  ),
                  child:Text(item['content']??'',style:const TextStyle(height:1.5,color:Color(0xFF243B59))),
                ));
              },
            )),
          if(aiLoading)const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Row(children:[SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)),SizedBox(width:8),Text('در حال فکر کردن...',style:TextStyle(color:Color(0xFF536782),fontSize:12))])),
          if(aiError!=null)Padding(padding:const EdgeInsets.only(bottom:8),child:Text(aiError!,style:const TextStyle(color:Colors.redAccent,fontSize:12))),
          Wrap(spacing:6,children:[
            ActionChip(label:const Text('ماشین‌های برقی'),onPressed:aiLoading?null:()=>setState(()=>aiInput.text='ماشین‌های برقی Slimefun چطور کار می‌کنند؟')),
            ActionChip(label:const Text('ساخت فارم'),onPressed:aiLoading?null:()=>setState(()=>aiInput.text='برای شروع یک فارم خودکار کم‌هزینه پیشنهاد بده.')),
          ]),
          const SizedBox(height:8),
          Row(crossAxisAlignment:CrossAxisAlignment.end,children:[
            Expanded(child:TextField(controller:aiInput,minLines:1,maxLines:4,maxLength:1200,onSubmitted:(_)=>askAi(),decoration:const InputDecoration(counterText:'',hintText:'سؤالت را بنویس...',isDense:true))),
            const SizedBox(width:8),
            IconButton.filled(onPressed:aiLoading?null:askAi,icon:const Icon(Icons.send_rounded),tooltip:'ارسال پرسش'),
          ]),
        ])),
      ],
    );
  }
}


class SocialLinksPage extends StatefulWidget {
 const SocialLinksPage({super.key});
 @override State<SocialLinksPage> createState()=>_SocialLinksPageState();
}
class _SocialLinksPageState extends State<SocialLinksPage>{
 bool loading=true; String rubika='',myket='';
 @override void initState(){super.initState();load();}
 Future<void> load() async {
  try { final r=await http.get(Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=social-links'),headers:{'apikey':supabaseAnonKey,'Cache-Control':'no-cache'}).timeout(const Duration(seconds:12));
   final d=jsonDecode(r.body) as Map<String,dynamic>;
   if(r.statusCode==200&&d['ok']==true){rubika=d['links']?['rubika']?.toString()??'';myket=d['links']?['myket']?.toString()??'';}
  } catch(_){}
  if(mounted)setState(()=>loading=false);
 }
 Widget tile(String title,String url,IconData icon)=>Padding(padding:const EdgeInsets.only(bottom:12),child:GlassPanel(child:ListTile(
  leading:Icon(icon,color:electricBlue,size:30),title:Text(title,style:const TextStyle(fontWeight:FontWeight.bold)),
  subtitle:Text(url.isEmpty?'لینک هنوز توسط مالک تنظیم نشده است.':url,textDirection:TextDirection.ltr,maxLines:2,overflow:TextOverflow.ellipsis),
  trailing:const Icon(Icons.copy,color:electricBlue),
  onTap:url.isEmpty?null:() async {final uri=Uri.tryParse(url);if(uri!=null && await canLaunchUrl(uri)){await launchUrl(uri,mode:LaunchMode.externalApplication);}else if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('باز کردن لینک ممکن نشد.')));}}
 )));
 @override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(20),children:[
  const Text('ما در فضای مجازی',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),
  const SizedBox(height:8),const Text('راه‌های رسمی ارتباط با Nexus Craft',style:TextStyle(color:Color(0xFF536782))),
  const SizedBox(height:18),if(loading)const Center(child:CircularProgressIndicator()) else ...[
   tile('روبیکا',rubika,Icons.chat_bubble_outline),tile('مایکت',myket,Icons.shop_outlined),
   if(rubika.isEmpty&&myket.isEmpty)const InfoCard(icon:Icons.link_off,title:'هنوز لینکی ثبت نشده',body:'مالک می‌تواند لینک‌ها را از پنل مدیریت تنظیم کند.'),
   Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:load,icon:const Icon(Icons.refresh),label:const Text('تازه‌سازی')))
  ]
 ]);
}
class SocialLinksEditor extends StatefulWidget{
 const SocialLinksEditor({super.key});
 @override State<SocialLinksEditor> createState()=>_SocialLinksEditorState();
}
class _SocialLinksEditorState extends State<SocialLinksEditor>{
 final rubika=TextEditingController(),myket=TextEditingController();bool loading=true,saving=false;String? error;
 @override void initState(){super.initState();load();}
 Future<Map<String,dynamic>> call(String method,{Map<String,dynamic>? body}) async {
  final s=await _freshSession();if(s==null)throw Exception('ورود دوباره لازم است.');
  final u=Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=social-links');
  final h={'apikey':supabaseAnonKey,'Authorization':'Bearer ${s.accessToken}','Cache-Control':'no-cache'};
  final r=method=='GET'?await http.get(u,headers:h):await http.post(u,headers:{...h,'Content-Type':'application/json'},body:jsonEncode(body??{}));
  final d=jsonDecode(r.body) as Map<String,dynamic>;if(r.statusCode<200||r.statusCode>=300||d['ok']!=true)throw Exception(d['error']??'خطا');return d;
 }
 Future<void> load() async {setState(()=>loading=true);try{final d=await call('GET');rubika.text=d['links']?['rubika']?.toString()??'';myket.text=d['links']?['myket']?.toString()??'';error=null;}catch(e){error=e.toString();}if(mounted)setState(()=>loading=false);}
 Future<void> save() async {setState(()=>saving=true);try{await call('POST',body:{'rubika':rubika.text.trim(),'myket':myket.text.trim()});if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لینک‌ها ذخیره شدند.')));}catch(e){error=e.toString();}if(mounted)setState(()=>saving=false);}
 @override void dispose(){rubika.dispose();myket.dispose();super.dispose();}
 @override Widget build(BuildContext context)=>GlassPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
  if(loading)const Center(child:CircularProgressIndicator()) else ...[
   TextField(controller:rubika,textDirection:TextDirection.ltr,decoration:const InputDecoration(labelText:'لینک روبیکا',hintText:'https://rubika.ir/...')),
   const SizedBox(height:10),TextField(controller:myket,textDirection:TextDirection.ltr,decoration:const InputDecoration(labelText:'لینک مایکت',hintText:'https://myket.ir/app/...')),
   if(error!=null)Text(error!,style:const TextStyle(color:Colors.red)),const SizedBox(height:10),
   FilledButton(onPressed:saving?null:save,child:Text(saving?'در حال ذخیره...':'ذخیره لینک‌ها'))
  ]
 ]));
}

class ManagementPage extends StatefulWidget {
  final String role;
  const ManagementPage({super.key, required this.role});
  @override State<ManagementPage> createState() => _ManagementPageState();
}

class _ManagementPageState extends State<ManagementPage> {
  final player = TextEditingController();
  final reason = TextEditingController();
  final rankPlayer = TextEditingController();
  final rankNote = TextEditingController();
  List<Map<String, dynamic>> ranks = [];
  String? selectedRank;
  bool ranksLoading = false, rankBusy = false;
  String action = 'kick';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.role == 'admin' || widget.role == 'owner') loadRanks();
  }

  Future<void> loadRanks() async {
    setState(() => ranksLoading = true);
    try {
      final response = await http.get(
        Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=rank-catalog'),
        headers: {'apikey': supabaseAnonKey},
      ).timeout(const Duration(seconds: 15));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['ok'] == true) {
        ranks = (data['ranks'] as List? ?? []).cast<Map<String, dynamic>>();
        selectedRank ??= ranks.isNotEmpty ? ranks.first['rank_key']?.toString() : null;
      }
    } catch (_) {}
    if (mounted) setState(() => ranksLoading = false);
  }

  Future<void> changeRank(bool revoke) async {
    final session = await _freshSession();
    if (session == null || rankPlayer.text.trim().isEmpty || selectedRank == null) return;
    setState(() => rankBusy = true);
    try {
      final response = await http.post(
        Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=${revoke ? 'rank-revoke' : 'rank-assign'}'),
        headers: {'apikey': supabaseAnonKey, 'Authorization': 'Bearer ${session.accessToken}', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'playerName': rankPlayer.text.trim(),
          'rankKey': selectedRank,
          if (revoke) 'reason': rankNote.text.trim() else 'note': rankNote.text.trim(),
        }),
      ).timeout(const Duration(seconds: 15));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode >= 200 && response.statusCode < 300 && data['ok'] == true) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(revoke ? 'رتبه از بازیکن برداشته شد.' : 'رتبه برای بازیکن ثبت شد.')));
        rankPlayer.clear();
        rankNote.clear();
      } else {
        final msg = response.statusCode == 403 ? 'دسترسی لازم را نداری.' : data['error']?.toString() ?? 'عملیات رتبه انجام نشد.';
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ارتباط با سرویس رتبه برقرار نشد.')));
    }
    if (mounted) setState(() => rankBusy = false);
  }

  List<String> get actions => widget.role == 'staff'
      ? ['kick', 'mute', 'unmute']
      : ['kick', 'ban', 'pardon', 'mute', 'unmute', 'broadcast', if (widget.role == 'owner') 'console'];

  String label(String value) => switch (value) {
    'kick' => 'اخراج بازیکن',
    'ban' => 'مسدود کردن',
    'pardon' => 'رفع مسدودیت',
    'mute' => 'ساکت کردن',
    'unmute' => 'رفع سکوت',
    'broadcast' => 'ارسال پیام در چت سرور',
    'console' => 'فرمان کنسول سرور (فقط مالک)',
    _ => value,
  };

  Future<void> submit() async {
    final session = await _freshSession();
    if (!mounted) return;
    if (session == null || (action != 'broadcast' && action != 'console' && player.text.trim().isEmpty)) return;
    if (action == 'console') {
      final approved = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('اجرای فرمان مالک'),
        content: const Text('این فرمان با دسترسی کنسول اجرا می‌شود و می‌تواند تنظیمات یا داده‌های سرور را تغییر دهد. فقط فرمانی را وارد کن که از نتیجه آن مطمئنی.'),
        actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لغو')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('تأیید و اجرا'))],
      ));
      if (!mounted || approved != true) return;
    }
    setState(() => busy = true);
    try {
      final response = await http.post(
        Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=command'),
        headers: {
          'apikey': supabaseAnonKey,
          'Authorization': 'Bearer ${session.accessToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'type': action,
          'player': (action == 'broadcast' || action == 'console') ? 'Server' : player.text.trim(),
          'reason': reason.text.trim(),
          if (action == 'broadcast') 'message': reason.text.trim(),
          if (action == 'console') 'command': reason.text.trim(),
          if (action == 'mute') 'durationSeconds': 3600,
        }),
      ).timeout(const Duration(seconds: 15));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 202 && data['ok'] == true) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('فرمان با موفقیت در صف اجرا قرار گرفت.')),
          );
        }
        player.clear();
        reason.clear();
      } else {
        final message = response.statusCode == 403
            ? 'دسترسی لازم برای این عملیات را نداری.'
            : 'فرمان ثبت نشد. دوباره تلاش کن.';
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ارتباط با سرور برقرار نشد.')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() { player.dispose(); reason.dispose(); rankPlayer.dispose(); rankNote.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      if (widget.role == 'owner') ...[
        const Text('لینک‌های فضای مجازی', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const SocialLinksEditor(),
        const SizedBox(height: 16),
      ],
      const Row(children: [
        Icon(Icons.admin_panel_settings_outlined, color: electricBlue, size: 30),
        SizedBox(width: 12),
        Text('پنل مدیریت', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
      ]),
      const SizedBox(height: 8),
      Text('سطح دسترسی: ${widget.role}', style: const TextStyle(color: Color(0xFF40536F))),
      const SizedBox(height: 18),
      GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(
          initialValue: action,
          decoration: const InputDecoration(labelText: 'نوع عملیات'),
          items: actions.map((item) => DropdownMenuItem(value: item, child: Text(label(item)))).toList(),
          onChanged: busy ? null : (value) => setState(() => action = value ?? actions.first),
        ),
        const SizedBox(height: 12),
        if (action != 'broadcast' && action != 'console') ...[
          TextField(controller: player, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'نام بازیکن')),
          const SizedBox(height: 12),
        ],
        TextField(controller: reason, maxLength: 200, maxLines: (action == 'broadcast' || action == 'console') ? 3 : 1,
          decoration: InputDecoration(labelText: action == 'broadcast' ? 'متن پیام عمومی' : action == 'console' ? 'فرمان کنسول (با یا بدون /)' : 'دلیل (اختیاری)')),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: busy ? null : submit,
          icon: const Icon(Icons.send),
          label: Text(busy ? 'در حال ارسال...' : 'ارسال فرمان'),
        ),
      ])),
      if (widget.role == 'admin' || widget.role == 'owner') ...[
        const SizedBox(height: 18),
        const Text('مدیریت رتبه‌ها', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (ranksLoading) const Center(child: CircularProgressIndicator()),
          if (!ranksLoading && ranks.isEmpty) const Text('فهرست رتبه‌ها در دسترس نیست؛ دوباره بارگذاری کن.', style: TextStyle(color: Color(0xFF536782))),
          if (ranks.isNotEmpty) DropdownButtonFormField<String>(
            initialValue: selectedRank,
            decoration: const InputDecoration(labelText: 'رتبه'),
            items: ranks.map((r) => DropdownMenuItem<String>(
              value: r['rank_key']?.toString(),
              child: Text(r['display_name']?.toString() ?? r['rank_key']?.toString() ?? ''),
            )).toList(),
            onChanged: rankBusy ? null : (v) => setState(() => selectedRank = v),
          ),
          const SizedBox(height: 10),
          TextField(controller: rankPlayer, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'نام بازیکن لینک‌شده')),
          const SizedBox(height: 10),
          TextField(controller: rankNote, maxLength: 300, decoration: const InputDecoration(labelText: 'یادداشت یا دلیل (اختیاری)')),
          Row(children: [
            Expanded(child: FilledButton(onPressed: rankBusy ? null : () => changeRank(false), child: Text(rankBusy ? 'لطفاً صبر کن...' : 'اعطای رتبه'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(onPressed: rankBusy ? null : () => changeRank(true), child: const Text('لغو رتبه'))),
          ]),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: ranksLoading ? null : loadRanks, icon: const Icon(Icons.refresh), label: const Text('تازه‌سازی رتبه‌ها'))),
        ])),
      ],
      if (widget.role == 'owner') ...[const SizedBox(height: 22), const OwnerControlPanel()],
      const SizedBox(height: 14),
      const Text('فرمان‌ها ابتدا در صف امن ثبت و سپس توسط NexusBridge اجرا می‌شوند. اجرای فرمان کنسول فقط برای نقش مالک فعال است و در گزارش عملیات ثبت می‌شود.', style: TextStyle(color: Color(0xFF536782), height: 1.6)),
    ],
  );
}

class DashboardPage extends StatelessWidget {
  final bool isGuest;
  const DashboardPage({super.key, required this.isGuest});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(18), children: [
    Row(children: [
      const AnimatedBrandMark(size: 30),
      const SizedBox(width: 10),
      const Expanded(child: Text('NEXUS CRAFT', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 1.4))),
      if (isGuest) const GuestTag(),
      if (!isGuest) IconButton(onPressed: () async => Supabase.instance.client.auth.signOut(), icon: const Icon(Icons.logout)),
    ]),
    const SizedBox(height: 18),
    Text(isGuest ? 'خوش آمدی، مهمان!' : 'داشبورد سرور', style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
    const SizedBox(height: 14),
    const LiveServerPanel(compact: true),
    const SizedBox(height: 14),
    const SizedBox(height: 18),
    const Text('بخش‌های برنامه', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
    const SizedBox(height: 10),
    const FeatureTile(icon: Icons.groups_outlined, title: 'بازیکنان', subtitle: 'مشاهده بخش بازیکنان سرور'),
    const FeatureTile(icon: Icons.people_outline, title: 'دوستان', subtitle: 'ارسال و مدیریت درخواست‌های دوستی'),
    const FeatureTile(icon: Icons.chat_bubble_outline, title: 'پیام‌ها', subtitle: 'ارسال و دریافت پیام خصوصی بین حساب‌های لینک‌شده'),
    if (isGuest) const Padding(padding: EdgeInsets.only(top: 12), child: Text('برای استفاده از امکانات تعاملی، ابتدا حساب بساز یا وارد شو.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF9FC7FF)))),
  ]);
}

class PlayersPage extends StatelessWidget {
  const PlayersPage({super.key});
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: const [
      Row(children: [Icon(Icons.groups_outlined, color: Color(0xFF8DBBFF), size: 30), SizedBox(width: 12), Text('بازیکنان سرور', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold))]),
      SizedBox(height: 12),
      Text('اطلاعات عمومی سرور به‌صورت خودکار تازه‌سازی می‌شود. فهرست اسامی به تنظیمات نمایش سرور وابسته است.', style: TextStyle(color: Color(0xFF40536F), height: 1.6)),
      SizedBox(height: 20),
      LiveServerPanel(compact: false),
    ],
  );
}


Color? minecraftLegacyColor(String code) {
  const colors = <String, Color>{
    '0': Color(0xFF000000), '1': Color(0xFF0000AA),
    '2': Color(0xFF00AA00), '3': Color(0xFF00AAAA),
    '4': Color(0xFFAA0000), '5': Color(0xFFAA00AA),
    '6': Color(0xFFFFAA00), '7': Color(0xFFAAAAAA),
    '8': Color(0xFF555555), '9': Color(0xFF5555FF),
    'a': Color(0xFF55FF55), 'b': Color(0xFF55FFFF),
    'c': Color(0xFFFF5555), 'd': Color(0xFFFF55FF),
    'e': Color(0xFFFFFF55), 'f': Color(0xFFFFFFFF),
  };
  return colors[code.toLowerCase()];
}

TextSpan minecraftFormattedSpan(String input, {TextStyle baseStyle = const TextStyle()}) {
  final children = <TextSpan>[];
  var buffer = StringBuffer();
  var style = baseStyle;

  void flush() {
    if (buffer.isNotEmpty) {
      children.add(TextSpan(text: buffer.toString(), style: style));
      buffer = StringBuffer();
    }
  }

  for (var i = 0; i < input.length; i++) {
    if (input[i] == '§' && i + 1 < input.length) {
      final code = input[++i].toLowerCase();
      final color = minecraftLegacyColor(code);
      if (color != null) {
        flush();
        style = baseStyle.copyWith(
          color: color,
          fontWeight: FontWeight.normal,
          fontStyle: FontStyle.normal,
          decoration: TextDecoration.none,
        );
      } else {
        switch (code) {
          case 'l':
            flush();
            style = style.copyWith(fontWeight: FontWeight.bold);
            break;
          case 'o':
            flush();
            style = style.copyWith(fontStyle: FontStyle.italic);
            break;
          case 'n':
            flush();
            style = style.copyWith(decoration: TextDecoration.underline);
            break;
          case 'm':
            flush();
            style = style.copyWith(decoration: TextDecoration.lineThrough);
            break;
          case 'r':
            flush();
            style = baseStyle;
            break;
          case 'k':
            // Obfuscated text is intentionally shown normally for readability.
            break;
        }
      }
    } else {
      buffer.write(input[i]);
    }
  }
  flush();
  return TextSpan(style: baseStyle, children: children);
}

class ServerStatus {
  final bool online;
  final int playersOnline;
  final int maxPlayers;
  final String version;
  final String serverName;
  final String motd;
  final List<String> players;
  final DateTime checkedAt;
  const ServerStatus({required this.online, required this.playersOnline, required this.maxPlayers, required this.version, required this.serverName, required this.motd, required this.players, required this.checkedAt});

  factory ServerStatus.fromControlJson(Map<String, dynamic> json) {
    final rawNames = json['player_names'];
    final names = rawNames is List
        ? rawNames.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    return ServerStatus(
      online: json['is_online'] == true,
      playersOnline: (json['online_players'] as num?)?.toInt() ?? 0,
      maxPlayers: (json['max_players'] as num?)?.toInt() ?? 0,
      version: json['minecraft_version']?.toString() ?? 'نامشخص',
      serverName: json['server_name']?.toString() ?? '§1Nexuscraft',
      motd: json['motd']?.toString() ?? '',
      players: names,
      checkedAt: DateTime.tryParse(json['updated_at']?.toString() ?? '') ?? DateTime.now(),
    );
  }

  factory ServerStatus.fromJson(Map<String, dynamic> json) {
    final p = json['players'] is Map ? json['players'] as Map : const {};
    final m = json['motd'] is Map ? json['motd'] as Map : const {};
    final list = p['list'] is List ? (p['list'] as List).map((e) => e is Map ? (e['name']?.toString() ?? '') : e.toString()).where((e) => e.isNotEmpty).toList() : <String>[];
    final motdLines = m['clean'] is List ? (m['clean'] as List).map((e) => e.toString()).toList() : <String>[];
    return ServerStatus(
      online: json['online'] == true,
      playersOnline: (p['online'] as num?)?.toInt() ?? 0,
      maxPlayers: (p['max'] as num?)?.toInt() ?? 0,
      version: json['version']?.toString() ?? 'نامشخص',
      serverName: '§1Nexuscraft',
      motd: motdLines.join('\n'),
      players: list,
      checkedAt: DateTime.now(),
    );
  }
}

class LiveServerPanel extends StatefulWidget {
  final bool compact;
  const LiveServerPanel({super.key, required this.compact});
  @override State<LiveServerPanel> createState() => _LiveServerPanelState();
}

class _LiveServerPanelState extends State<LiveServerPanel> {
  ServerStatus? status;
  bool loading = true;
  String? error;
  String playerQuery = '';
  Timer? timer;

  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(minutes: 1), (_) => refresh());
  }

  Future<void> refresh() async {
    try {
      final uri = Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=status');
      final response = await http.get(uri, headers: {'apikey': supabaseAnonKey}).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw Exception('HTTP ${response.statusCode}');
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      if (decoded['ok'] != true || decoded['server'] is! Map) throw Exception('Invalid backend response');
      final result = ServerStatus.fromControlJson(Map<String, dynamic>.from(decoded['server'] as Map));
      if (!mounted) return;
      setState(() { status = result; loading = false; error = null; });
    } catch (_) {
      if (!mounted) return;
      setState(() { loading = false; error = 'دریافت وضعیت سرور ممکن نشد. برای تلاش دوباره، تازه‌سازی کن.'; });
    }
  }

  @override
  void dispose() { timer?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final s = status;
    final visiblePlayers = s?.players.where((name) => name.toLowerCase().contains(playerQuery.trim().toLowerCase())).toList() ?? <String>[];
    return GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('سرور اینفو  |  SERVER INFO',
        style: TextStyle(color: Color(0xFF72E6C1), fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
      const SizedBox(height: 9),
      Row(children: [
        const Icon(Icons.hub_rounded, color: Color(0xFF8DBBFF)),
        const SizedBox(width: 10),
        Expanded(child: RichText(
          text: minecraftFormattedSpan(s?.serverName ?? '§1Nexuscraft',
            baseStyle: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: Color(0xFF102A4C))),
        )),
        IconButton(onPressed: loading ? null : refresh, tooltip: 'تازه‌سازی', icon: const Icon(Icons.refresh)),
      ]),
      const SizedBox(height: 4),
      Row(children:[
        const Expanded(child:SelectableText('nexuscraft.tgmc.ir',style:TextStyle(color:Color(0xFF40536F)))),
        IconButton(tooltip:'کپی آدرس سرور',onPressed:(){
          Clipboard.setData(const ClipboardData(text:'nexuscraft.tgmc.ir'));
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('آدرس سرور کپی شد.')));
        },icon:const Icon(Icons.copy_rounded,size:18)),
      ]),
      const SizedBox(height: 14),
      if (loading && s == null) const Center(child: Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator()))
      else if (s == null) Text(error ?? 'اطلاعات در دسترس نیست', style: const TextStyle(color: Colors.amberAccent))
      else ...[
        Row(children: [
          Icon(s.online ? Icons.check_circle : Icons.cancel, color: s.online ? Colors.greenAccent : Colors.redAccent),
          const SizedBox(width: 8),
          Text(s.online ? 'آنلاین' : 'آفلاین', style: TextStyle(fontWeight: FontWeight.bold, color: s.online ? Colors.greenAccent : Colors.redAccent)),
          const Spacer(),
          Text('${s.playersOnline} / ${s.maxPlayers} بازیکن', style: const TextStyle(fontWeight: FontWeight.bold)),
        ]),
        const SizedBox(height: 10),
        Row(children: [const Icon(Icons.gamepad_outlined, size: 18, color: Color(0xFF536782)), const SizedBox(width: 7), Text('نسخه: ${s.version}', style: const TextStyle(color: Color(0xFF40536F)))]),
        if (s.motd.isNotEmpty) Padding(
          padding: const EdgeInsets.only(top: 10),
          child: RichText(
            text: minecraftFormattedSpan(s.motd,
              baseStyle: const TextStyle(color: Color(0xFF40536F), height: 1.5)),
          ),
        ),
        if (!widget.compact) ...[
          const Divider(height: 26, color: Color(0xFFD8E2F0)),
          Row(children: [
            const Expanded(child: Text('بازیکنان قابل مشاهده', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
            Text('${s.players.length} نفر', style: const TextStyle(color: Color(0xFF536782), fontSize: 12)),
          ]),
          const SizedBox(height: 8),
          if (s.players.isNotEmpty)
            TextField(
              onChanged: (value) => setState(() => playerQuery = value),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'جست‌وجوی نام بازیکن', isDense: true),
            ),
          const SizedBox(height: 6),
          if (s.players.isEmpty)
            Text(s.online ? 'فهرست عمومی بازیکنان از طرف سرور ارائه نشده است.' : 'سرور آفلاین است.', style: const TextStyle(color: Color(0xFF536782)))
          else if (visiblePlayers.isEmpty)
            const Text('بازیکنی با این نام پیدا نشد.', style: TextStyle(color: Color(0xFF536782)))
          else
            ...visiblePlayers.map((name) => ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: const Icon(Icons.person, color: Color(0xFF8DBBFF)), title: Text(name))),
        ],
        const SizedBox(height: 8),
        Text('آخرین بررسی: ${TimeOfDay.fromDateTime(s.checkedAt).format(context)}', style: const TextStyle(color: Color(0xFF7C8BA0), fontSize: 11)),
      ],
      if (error != null && s != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: const TextStyle(color: Colors.amberAccent, fontSize: 12))),
    ]));
  }
}

class FriendsPage extends StatefulWidget {
  final bool isGuest;
  const FriendsPage({super.key, required this.isGuest});
  @override State<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends State<FriendsPage> {
  final playerName = TextEditingController();
  List<Map<String, dynamic>> friends = [];
  bool loading = false, sending = false;
  String? error;
  Timer? refreshTimer;

  Future<Map<String, dynamic>> request(String action, {Map<String, dynamic>? data, bool get = false}) async {
    final session = await _freshSession();
    if (session == null) throw Exception('ورود لازم است');
    final uri = Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=$action');
    final headers = {'apikey': supabaseAnonKey, 'Authorization': 'Bearer ${session.accessToken}', 'Cache-Control': 'no-cache, no-store', 'Pragma': 'no-cache'};
    final response = get
      ? await http.get(uri, headers: headers).timeout(const Duration(seconds: 15))
      : await http.post(uri, headers: {...headers, 'Content-Type': 'application/json'}, body: jsonEncode(data ?? {})).timeout(const Duration(seconds: 15));
    final result = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) throw Exception(result['error']?.toString() ?? 'خطا');
    return result;
  }

  Future<void> refresh() async {
    if (widget.isGuest) return;
    setState(() { loading = true; error = null; });
    try {
      final result = await request('friends', get: true);
      friends = (result['friends'] as List? ?? []).cast<Map<String, dynamic>>();
    } catch (e) { error = e.toString().replaceFirst('Exception: ', ''); }
    if (mounted) setState(() => loading = false);
  }

  Future<void> addFriend() async {
    if (playerName.text.trim().isEmpty) return;
    setState(() => sending = true);
    try {
      await request('friends', data: {'operation':'request','playerName':playerName.text.trim()});
      playerName.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('درخواست دوستی ارسال شد.')));
      await refresh();
    } catch (e) {
      final message = e.toString().contains('incoming_request_exists')
          ? 'این بازیکن قبلاً برایت درخواست فرستاده؛ درخواست را از فهرست قبول کن.'
          : e.toString().replaceFirst('Exception: ', '');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      await refresh();
    }
    if (mounted) setState(() => sending = false);
  }

  Future<void> act(Map<String,dynamic> item, String operation) async {
    try { await request('friends', data: {'operation':operation,'id':item['id']}); await refresh(); }
    catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
  }

  @override
  void initState() { super.initState(); refresh(); refreshTimer = Timer.periodic(const Duration(seconds: 20), (_) => refresh()); }
  @override
  void dispose() { refreshTimer?.cancel(); playerName.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    if (widget.isGuest) return const SectionPage(icon: Icons.people_outline, title: 'دوستان', subtitle: 'مهمان اجازه مدیریت دوستان را ندارد.', child: InfoCard(icon: Icons.lock, title: 'بخش اعضا', body: 'برای استفاده از سیستم دوستان وارد حساب شو.'));
    return ListView(padding: const EdgeInsets.all(20), children: [
      Row(children: [const Expanded(child: Text('دوستان', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold))), IconButton(onPressed: refresh, icon: const Icon(Icons.refresh))]),
      const SizedBox(height: 12),
      GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('افزودن دوست با نام ماینکرفت متصل‌شده', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        TextField(controller: playerName, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Minecraft username')),
        const SizedBox(height: 8),
        FilledButton(onPressed: sending ? null : addFriend, child: Text(sending ? 'در حال ارسال...' : 'ارسال درخواست دوستی')),
      ])),
      const SizedBox(height: 14),
      if (loading) const Center(child: CircularProgressIndicator()),
      if (error != null) Text(error!, style: const TextStyle(color: Colors.redAccent)),
      if (!loading && friends.isEmpty) const InfoCard(icon: Icons.people_outline, title: 'هنوز دوستی نداری', body: 'نام ماینکرفت دوستت را وارد کن تا درخواست دوستی بفرستی.'),
      ...friends.map((item) {
        final incoming = item['incoming'] == true && item['status'] == 'pending';
        final pending = item['status'] == 'pending';
        return Padding(padding: const EdgeInsets.only(bottom: 8), child: GlassPanel(child: Row(children: [
          const CircleAvatar(child: Icon(Icons.person)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(item['display_name']?.toString() ?? 'بازیکن', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(item['minecraft_name']?.toString() ?? '', style: const TextStyle(color: Color(0xFF536782))),
            Text(incoming ? 'درخواست دریافتی' : pending ? 'در انتظار پاسخ' : 'دوست', style: const TextStyle(color: Color(0xFF8DBBFF), fontSize: 11)),
          ])),
          if (incoming) IconButton(onPressed: () => act(item,'accept'), icon: const Icon(Icons.check_circle, color: Colors.greenAccent)),
          IconButton(onPressed: () => act(item, incoming ? 'reject' : 'remove'), icon: const Icon(Icons.person_remove_outlined, color: Colors.redAccent)),
        ])));
      }),
    ]);
  }
}

class MessagesPage extends StatefulWidget {
  final bool isGuest;
  const MessagesPage({super.key, required this.isGuest});
  @override State<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends State<MessagesPage> {
  final recipient = TextEditingController();
  final body = TextEditingController();
  List<Map<String, dynamic>> messages = [];
  bool loading = false, sending = false;
  String? error;
  Timer? refreshTimer;

  Future<Map<String, dynamic>> request(String action, {Map<String, dynamic>? data, bool get = false}) async {
    final session = await _freshSession();
    if (session == null) throw Exception('ورود لازم است');
    final uri = Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=$action');
    final response = get
        ? await http.get(uri, headers: {'apikey': supabaseAnonKey, 'Authorization': 'Bearer ${session.accessToken}'})
        : await http.post(uri, headers: {'apikey': supabaseAnonKey, 'Authorization': 'Bearer ${session.accessToken}', 'Content-Type': 'application/json'}, body: jsonEncode(data ?? {}));
    final result = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(result['error']?.toString() ?? 'خطا در ارتباط');
    }
    return result;
  }

  Future<void> refresh() async {
    if (widget.isGuest || loading) return;
    setState(() { loading = true; error = null; });
    try {
      final result = await request('messages', get: true);
      messages = (result['messages'] as List? ?? []).cast<Map<String, dynamic>>();
    } catch (e) { error = e.toString().replaceFirst('Exception: ', ''); }
    if (mounted) setState(() => loading = false);
  }

  Future<void> send() async {
    if (recipient.text.trim().isEmpty || body.text.trim().isEmpty) return;
    setState(() => sending = true);
    try {
      await request('messages', data: {'recipientName': recipient.text.trim(), 'body': body.text.trim()});
      body.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('پیام در صف تحویل ثبت شد؛ فقط گیرنده آن را در چت سرور می‌بیند.')));
      await refresh();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
    if (mounted) setState(() => sending = false);
  }

  @override
  void initState() { super.initState(); refresh(); refreshTimer = Timer.periodic(const Duration(seconds: 8), (_) => refresh()); }
  @override
  void dispose() { refreshTimer?.cancel(); recipient.dispose(); body.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    if (widget.isGuest) return const SectionPage(icon: Icons.chat, title: 'پیام‌ها', subtitle: 'مهمان اجازه مشاهده گفتگوها را ندارد.', child: InfoCard(icon: Icons.lock, title: 'بخش خصوصی', body: 'برای استفاده از پیام‌ها وارد حساب شو.'));
    final myId = Supabase.instance.client.auth.currentUser?.id;
    return ListView(padding: const EdgeInsets.all(20), children: [
      Row(children: [const Expanded(child: Text('پیام‌های خصوصی', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold))), IconButton(onPressed: loading ? null : refresh, icon: const Icon(Icons.refresh))]),
      const SizedBox(height: 12),
      GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('ارسال پیام به بازیکن متصل‌شده', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        TextField(controller: recipient, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'نام ماینکرفت گیرنده')),
        const SizedBox(height: 10),
        TextField(controller: body, maxLines: 3, maxLength: 1000, decoration: const InputDecoration(labelText: 'متن پیام')),
        FilledButton.icon(onPressed: sending ? null : send, icon: const Icon(Icons.send), label: Text(sending ? 'در حال ارسال...' : 'ارسال پیام')),
      ])),
      const SizedBox(height: 16),
      if (loading) const Center(child: CircularProgressIndicator()),
      if (error != null) Text(error!, style: const TextStyle(color: Colors.redAccent)),
      if (!loading && messages.isEmpty) const InfoCard(icon: Icons.inbox_outlined, title: 'صندوق پیام خالی است', body: 'وقتی پیامی دریافت یا ارسال کنی، اینجا نمایش داده می‌شود.'),
      ...messages.map((m) {
        final sent = m['sender_id'] == myId;
        return Padding(padding: const EdgeInsets.only(bottom: 8), child: GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(sent ? 'ارسالی' : 'دریافتی', style: TextStyle(color: sent ? const Color(0xFF8DBBFF) : Colors.greenAccent, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(m['body']?.toString() ?? '', style: const TextStyle(height: 1.5)),
          const SizedBox(height: 5),
          Text(m['created_at']?.toString() ?? '', style: const TextStyle(color: Color(0xFF7C8BA0), fontSize: 10)),
          if (sent) ...[
            const SizedBox(height: 5),
            Text(
              switch (m['delivery_status']?.toString() ?? 'not_queued') {
                'delivered' => 'تحویل‌شده به پلیر در سرور',
                'queued' => 'در صف تحویل؛ هنگام آنلاین‌شدن پلیر ارسال می‌شود',
                _ => 'وضعیت تحویل نامشخص',
              },
              style: TextStyle(fontSize: 11,
                color: m['delivery_status'] == 'delivered' ? Colors.green : const Color(0xFF536782)),
            ),
          ],
        ])));
      }),
    ]);
  }
}



class TasksPage extends StatefulWidget {
  final bool isGuest;
  const TasksPage({super.key, required this.isGuest});
  @override State<TasksPage> createState() => _TasksPageState();
}
class _TasksPageState extends State<TasksPage> {
  List<Map<String,dynamic>> tasks=[];
  bool loading=false,saving=false;
  String? loadError;
  String filter='all', query='';
  Timer? refreshTimer;
  final Set<String> busyIds={};
  Future<Map<String,dynamic>> request(String action,{Map<String,dynamic>? data,bool get=false}) async {
    final session=await _freshSession();
    if(session==null)throw Exception('ورود لازم است');
    final uri=Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=$action');
    final response=get
      ?await http.get(uri,headers:{'apikey':supabaseAnonKey,'Authorization':'Bearer ${session.accessToken}'}).timeout(const Duration(seconds:15))
      :await http.post(uri,headers:{'apikey':supabaseAnonKey,'Authorization':'Bearer ${session.accessToken}','Content-Type':'application/json'},body:jsonEncode(data??{})).timeout(const Duration(seconds:15));
    final decoded=jsonDecode(response.body);
    if(decoded is! Map<String,dynamic>)throw Exception('پاسخ سرور معتبر نیست');
    if(response.statusCode<200||response.statusCode>=300)throw Exception(decoded['error']?.toString()??'خطا در ارتباط با سرور');
    return decoded;
  }
  void showError(Object error){if(!mounted)return;ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(error.toString().replaceFirst('Exception: ','')),behavior:SnackBarBehavior.floating));}
  Future<void> refresh() async {
    if(widget.isGuest||loading)return;
    setState(()=>loading=true);
    try{
      final result=await request('tasks',get:true),raw=result['tasks'];
      if(raw is! List)throw Exception('ساختار فهرست تسک‌ها نامعتبر است');
      final loaded=raw.whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList();
      if(mounted)setState(() { tasks=loaded; loadError=null; });
    }catch(e){if(mounted)setState(()=>loadError=e.toString().replaceFirst('Exception: ',''));showError(e);}
    finally{if(mounted)setState(()=>loading=false);}
  }
  Future<void> editTask([Map<String,dynamic>? task]) async {
    if(saving)return;
    final title=TextEditingController(text:task?['title']?.toString()??'');
    final description=TextEditingController(text:task?['description']?.toString()??'');
    DateTime? dueDate=DateTime.tryParse(task?['due_at']?.toString()??'');
    String priority=task?['priority']?.toString()??'normal';
    final result=await showDialog<Map<String,dynamic>>(context:context,builder:(dialogContext)=>StatefulBuilder(
      builder:(context,setDialogState)=>AlertDialog(
        title:Text(task==null?'ساخت تسک جدید':'ویرایش تسک'),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          TextField(controller:title,maxLength:100,decoration:const InputDecoration(labelText:'عنوان تسک')),
          const SizedBox(height:8),
          TextField(controller:description,maxLength:1000,maxLines:3,decoration:const InputDecoration(labelText:'توضیحات')),
          const SizedBox(height:8),
          DropdownButtonFormField<String>(
            initialValue:priority,
            decoration:const InputDecoration(labelText:'اولویت'),
            items:const [
              DropdownMenuItem(value:'low',child:Text('کم')),
              DropdownMenuItem(value:'normal',child:Text('معمولی')),
              DropdownMenuItem(value:'high',child:Text('زیاد')),
            ],
            onChanged:(v)=>setDialogState(()=>priority=v??'normal'),
          ),
          const SizedBox(height:8),
          Row(children:[
            Expanded(child:Text(dueDate==null?'بدون مهلت': 'مهلت: ${dueDate!.year}/${dueDate!.month}/${dueDate!.day}',style:const TextStyle(fontSize:13))),
            TextButton.icon(
              onPressed:()async{
                final picked=await showDatePicker(context:dialogContext,initialDate:dueDate??DateTime.now(),firstDate:DateTime(2020),lastDate:DateTime(2100));
                if(picked!=null)setDialogState(()=>dueDate=picked);
              },
              icon:const Icon(Icons.calendar_month),label:const Text('انتخاب تاریخ'),
            ),
          ]),
          if(dueDate!=null)Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()=>setDialogState(()=>dueDate=null),child:const Text('حذف مهلت'))),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('لغو')),
          FilledButton(onPressed:()=>Navigator.pop(dialogContext,{
            'title':title.text.trim(),'description':description.text.trim(),'priority':priority,
            'dueAt':dueDate==null?null:DateTime(dueDate!.year,dueDate!.month,dueDate!.day,23,59).toUtc().toIso8601String(),
          }),child:Text(task==null?'ساخت':'ذخیره')),
        ],
      ),
    ));
    if(result==null){title.dispose();description.dispose();return;}
    if(result['title'].toString().isEmpty){title.dispose();description.dispose();showError('عنوان تسک را وارد کن.');return;}
    setState(()=>saving=true);
    try{
      await request('tasks',data:{
        'operation':task==null?'create':'update',
        if(task!=null)'id':task['id'],
        ...result,
      });
      await refresh();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(task==null?'تسک ساخته شد.':'تسک ویرایش شد.')));
    } catch (error) {
      showError(error);
    } finally {
      title.dispose();
      description.dispose();
      if (mounted) {
        setState(() {
          saving = false;
        });
      }
    }
  }
  Future<void> toggle(Map<String,dynamic> task) async {
    final id=task['id']?.toString()??'';
    if(id.isEmpty||!busyIds.add(id))return;
    if(mounted)setState((){});
    try{await request('tasks',data:{'operation':'toggle','id':id});await refresh();}
    catch(e){showError(e);}
    finally{busyIds.remove(id);if(mounted)setState((){});}
  }
  Future<void> remove(Map<String,dynamic> task) async {
    final id=task['id']?.toString()??'';
    if(id.isEmpty||!busyIds.add(id))return;
    try{
      final confirm=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('حذف تسک'),content:Text('تسک «${task['title']??''}» حذف شود؟'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('لغو')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حذف'))]));
      if(confirm!=true)return;
      await request('tasks',data:{'operation':'delete','id':id});await refresh();
    }catch(e){showError(e);}
    finally{busyIds.remove(id);if(mounted)setState((){});}
  }
  String priorityLabel(dynamic value)=>switch(value){'high'=>'اولویت زیاد','low'=>'اولویت کم',_=>'اولویت معمولی'};
  Color priorityColor(dynamic value)=>switch(value){'high'=>Colors.redAccent,'low'=>Colors.blueGrey,_=>electricBlue};
  String dateLabel(dynamic value){
    final date=DateTime.tryParse(value?.toString()??'');
    if(date==null)return 'بدون مهلت';
    return '${date.toLocal().year}/${date.toLocal().month}/${date.toLocal().day}';
  }
  List<Map<String,dynamic>> get visibleTasks {
    final now=DateTime.now();
    return tasks.where((task){
      final done=task['is_done']==true;
      final due=DateTime.tryParse(task['due_at']?.toString()??'');
      final overdue=!done&&due!=null&&due.isBefore(now);
      final matchesFilter=switch(filter){'open'=>!done,'done'=>done,'overdue'=>overdue,_=>true};
      final text='${task['title']??''} ${task['description']??''}'.toLowerCase();
      return matchesFilter&&text.contains(query.trim().toLowerCase());
    }).toList();
  }
  @override void initState(){super.initState();refresh();refreshTimer=Timer.periodic(const Duration(seconds:20),(_)=>refresh());}
  @override void dispose(){refreshTimer?.cancel();super.dispose();}
  @override Widget build(BuildContext context){
    if(widget.isGuest)return const SectionPage(icon:Icons.checklist,title:'تسک‌ها',subtitle:'تسک‌ها برای حساب‌های واردشده هستند.',child:InfoCard(icon:Icons.lock,title:'بخش خصوصی',body:'برای ساخت و مدیریت تسک وارد حساب شو.'));
    final completed=tasks.where((t)=>t['is_done']==true).length;
    final progress=tasks.isEmpty?0.0:completed/tasks.length;
    return ListView(padding:const EdgeInsets.all(18),children:[
      Row(children:[
        const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('مرکز وظایف',style:TextStyle(fontSize:24,fontWeight:FontWeight.w900)),
          Text('برنامه‌ریزی و پیگیری کارها',style:TextStyle(color:Color(0xFF536782))),
        ])),
        IconButton(onPressed:loading?null:refresh,tooltip:'تازه‌سازی',icon:const Icon(Icons.refresh)),
        FilledButton.icon(onPressed:saving?null:()=>editTask(),icon:const Icon(Icons.add),label:const Text('تسک جدید')),
      ]),
      const SizedBox(height:14),
      GlassPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[const Expanded(child:Text('پیشرفت کارها',style:TextStyle(fontWeight:FontWeight.w800))),Text('$completed از ${tasks.length}',style:const TextStyle(color:Color(0xFF536782)))]),
        const SizedBox(height:10),
        ClipRRect(borderRadius:BorderRadius.circular(20),child:LinearProgressIndicator(value:progress,minHeight:9,backgroundColor:const Color(0xFFE1EAF7))),
        const SizedBox(height:6),
        Text(tasks.isEmpty?'هنوز کاری ثبت نکردی.':'${(progress*100).round()}٪ تکمیل شده',style:const TextStyle(fontSize:12,color:Color(0xFF536782))),
      ])),
      const SizedBox(height:12),
      TextField(onChanged:(v)=>setState(()=>query=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'جست‌وجوی عنوان یا توضیحات')),
      const SizedBox(height:10),
      Wrap(spacing:8,runSpacing:8,children:[
        for(final item in const [('all','همه'),('open','باز'),('done','انجام‌شده'),('overdue','عقب‌افتاده')])
          ChoiceChip(label:Text(item.$2),selected:filter==item.$1,onSelected:(_)=>setState(()=>filter=item.$1)),
      ]),
      if(loading)const LinearProgressIndicator(),
      if(loadError!=null&&!loading)InfoCard(icon:Icons.cloud_off,title:'بارگذاری ناموفق بود',body:loadError!),
      if(!loading&&loadError==null&&visibleTasks.isEmpty)InfoCard(icon:Icons.task_alt,title:query.isEmpty?'چیزی در این فهرست نیست':'نتیجه‌ای پیدا نشد',body:query.isEmpty?'با دکمه تسک جدید یک کار اضافه کن.':'عبارت جست‌وجو یا فیلتر را تغییر بده.'),
      ...visibleTasks.map((task){
        final id=task['id']?.toString()??'',busy=busyIds.contains(id),done=task['is_done']==true;
        final priority=task['priority']?.toString()??'normal';
        final due=DateTime.tryParse(task['due_at']?.toString()??'');
        final overdue=!done&&due!=null&&due.isBefore(DateTime.now());
        return Padding(padding:const EdgeInsets.only(top:9),child:GlassPanel(child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Checkbox(value:done,onChanged:busy?null:(_)=>toggle(task)),
          Expanded(child:Padding(padding:const EdgeInsets.only(top:12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(task['title']?.toString()??'',style:TextStyle(fontWeight:FontWeight.w800,decoration:done?TextDecoration.lineThrough:null,color:done?const Color(0xFF8190A5):null)),
            if((task['description']?.toString()??'').isNotEmpty)Padding(padding:const EdgeInsets.only(top:4),child:Text(task['description'].toString(),style:const TextStyle(color:Color(0xFF536782),height:1.45))),
            const SizedBox(height:8),
            Wrap(spacing:7,runSpacing:6,children:[
              _TaskTag(text:priorityLabel(priority),color:priorityColor(priority)),
              _TaskTag(text:dateLabel(task['due_at']),color:overdue?Colors.redAccent:Colors.blueGrey),
              if(overdue)const _TaskTag(text:'عقب‌افتاده',color:Colors.redAccent),
              if(done)const _TaskTag(text:'تکمیل‌شده',color:Colors.green),
            ]),
          ]))),
          Column(children:[
            IconButton(tooltip:'ویرایش',onPressed:busy?null:()=>editTask(task),icon:const Icon(Icons.edit_outlined,color:electricBlue)),
            if(busy)const SizedBox(width:32,height:32,child:Padding(padding:EdgeInsets.all(7),child:CircularProgressIndicator(strokeWidth:2)))
            else IconButton(tooltip:'حذف',onPressed:()=>remove(task),icon:const Icon(Icons.delete_outline,color:Colors.redAccent)),
          ]),
        ])));
      }),
    ]);
  }
}
class _TaskTag extends StatelessWidget {
  final String text; final Color color;
  const _TaskTag({required this.text,required this.color});
  @override Widget build(BuildContext context)=>Container(
    padding:const EdgeInsets.symmetric(horizontal:9,vertical:5),
    decoration:BoxDecoration(color:color.withValues(alpha:.10),borderRadius:BorderRadius.circular(20),border:Border.all(color:color.withValues(alpha:.25))),
    child:Text(text,style:TextStyle(fontSize:10,fontWeight:FontWeight.w700,color:color)),
  );
}

class ProfilePage extends StatefulWidget {
  final bool isGuest;
  const ProfilePage({super.key, required this.isGuest});
  @override State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final displayName = TextEditingController();
  bool notifications = true, loading = false, saving = false;
  String? minecraftName, linkCode;
  DateTime? codeExpires;

  Future<Map<String, dynamic>> request(String action, {Map<String, dynamic>? data, bool get = false}) async {
    final session = await _freshSession();
    if (session == null) throw Exception('ورود لازم است');
    final uri = Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=$action');
    final headers = {'apikey': supabaseAnonKey, 'Authorization': 'Bearer ${session.accessToken}', 'Cache-Control': 'no-cache, no-store', 'Pragma': 'no-cache'};
    final response = get
      ? await http.get(uri, headers: headers).timeout(const Duration(seconds: 15))
      : await http.post(uri, headers: {...headers, 'Content-Type': 'application/json'}, body: jsonEncode(data ?? {})).timeout(const Duration(seconds: 15));
    final result = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) throw Exception(result['error']?.toString() ?? 'خطا');
    return result;
  }
  Future<void> refresh() async {
    if (widget.isGuest) return;
    setState(() => loading = true);
    try {
      final result = await request('profile', get: true);
      final p = result['profile'] as Map<String, dynamic>? ?? {};
      displayName.text = p['display_name']?.toString() ?? '';
      minecraftName = p['minecraft_name']?.toString();
      notifications = p['notifications_enabled'] != false;
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('بارگذاری پروفایل ناموفق بود: ${e.toString().replaceFirst('Exception: ', '')}')));
    }
    if (mounted) setState(() => loading = false);
  }
  Future<void> save() async {
    setState(() => saving = true);
    try {
      await request('profile', data: {'displayName':displayName.text.trim(),'notificationsEnabled':notifications});
      await refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تنظیمات ذخیره و دوباره از سرور خوانده شد.')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
    if (mounted) setState(() => saving = false);
  }
  Future<void> createLinkCode() async {
    try {
      final result = await request('link-code', data: {});
      setState(() { linkCode = result['code']?.toString(); codeExpires = DateTime.now().add(const Duration(minutes: 5)); });
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
  }
  @override
  void initState() { super.initState(); refresh(); }
  @override
  void dispose() { displayName.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    if (widget.isGuest) return SectionPage(icon: Icons.person_outline, title: 'پروفایل', subtitle: 'حالت مهمان', child: OutlinedButton.icon(onPressed: () => Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthPage()), (route) => false), icon: const Icon(Icons.login), label: const Text('ورود یا ساخت حساب')));
    final email = Supabase.instance.client.auth.currentUser?.email ?? 'کاربر';
    return ListView(padding: const EdgeInsets.all(20), children: [
      Row(children:[
        const Expanded(child:Text('پروفایل و تنظیمات',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold))),
        IconButton(onPressed:loading?null:refresh,tooltip:'تازه‌سازی پروفایل',icon:const Icon(Icons.refresh)),
      ]),
      const SizedBox(height: 12),
      GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(email, style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        TextField(controller: displayName, maxLength: 32, decoration: const InputDecoration(labelText: 'نام نمایشی')),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: notifications, onChanged: (v) => setState(() => notifications = v), title: const Text('اعلان‌ها فعال باشند')),
        FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'در حال ذخیره...' : 'ذخیره تنظیمات')),
      ])),
      const SizedBox(height: 14),
      GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('اتصال حساب ماینکرفت', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        const SizedBox(height: 8),
        Text(minecraftName == null || minecraftName!.isEmpty ? 'هنوز حساب بازی متصل نشده است.' : 'متصل‌شده: $minecraftName', style: const TextStyle(color: Color(0xFF40536F))),
        const SizedBox(height: 10),
        if (linkCode != null) ...[
          Row(mainAxisAlignment:MainAxisAlignment.center,children:[
            SelectableText(linkCode!,textAlign:TextAlign.center,style:const TextStyle(fontSize:28,letterSpacing:4,fontWeight:FontWeight.w900,color:Color(0xFF1769D2))),
            IconButton(tooltip:'کپی کد اتصال',onPressed:(){
              Clipboard.setData(ClipboardData(text:linkCode!));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('کد اتصال کپی شد.')));
            },icon:const Icon(Icons.copy_rounded)),
          ]),
          const Text('داخل سرور اجرا کن: /nexus link CODE', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF40536F))),
          const Text('این کد فقط ۵ دقیقه اعتبار دارد و یک‌بار مصرف است.', textAlign: TextAlign.center, style: TextStyle(color: Colors.amberAccent, fontSize: 12)),
        ],
        OutlinedButton.icon(onPressed: createLinkCode, icon: const Icon(Icons.link), label: const Text('ساخت کد اتصال')),
      ])),
      const SizedBox(height: 14),
      OutlinedButton.icon(onPressed: () async => Supabase.instance.client.auth.signOut(), icon: const Icon(Icons.logout), label: const Text('خروج از حساب')),
    ]);
  }
}

class SectionPage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget child;
  const SectionPage({super.key, required this.icon, required this.title, required this.subtitle, required this.child});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(20), children: [
    Row(children: [Icon(icon, color: const Color(0xFF8DBBFF), size: 30), const SizedBox(width: 12), Expanded(child: Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)))]),
    const SizedBox(height: 12),
    Text(subtitle, style: const TextStyle(color: Color(0xFF40536F), height: 1.6)),
    const SizedBox(height: 20),
    child,
  ]);
}

class InfoCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  const InfoCard({super.key, required this.icon, required this.title, required this.body});
  @override
  Widget build(BuildContext context) => GlassPanel(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(icon, color: const Color(0xFF8DBBFF), size: 28),
    const SizedBox(width: 14),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      const SizedBox(height: 6),
      Text(body, style: const TextStyle(color: Color(0xFF40536F), height: 1.5)),
    ])),
  ]));
}

class FeatureTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  const FeatureTile({super.key, required this.icon, required this.title, required this.subtitle});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 9), child: GlassPanel(child: Row(children: [
    Icon(icon, color: const Color(0xFF8DBBFF)),
    const SizedBox(width: 12),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
      Text(subtitle, style: const TextStyle(color: Color(0xFF536782), fontSize: 12)),
    ])),
    const Icon(Icons.chevron_right, color: Color(0xFF64748B)),
  ])));
}

class StatCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;
  const StatCard({super.key, required this.icon, required this.title, required this.value});
  @override
  Widget build(BuildContext context) => GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(icon, color: const Color(0xFF8DBBFF)),
    const SizedBox(height: 10),
    Text(value, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
    Text(title, style: const TextStyle(color: Color(0xFF536782))),
  ]));
}

class GuestTag extends StatelessWidget {
  const GuestTag({super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
    decoration: BoxDecoration(color: electricBlue.withValues(alpha: .18), borderRadius: BorderRadius.circular(30), border: Border.all(color: electricBlue.withValues(alpha: .5))),
    child: const Text('مهمان', style: TextStyle(color: Color(0xFFB8D7FF), fontSize: 12)),
  );
}

class GlassPanel extends StatelessWidget {
  final Widget child;
  const GlassPanel({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Colors.white, Color(0xFFF7FAFF)]),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: const Color(0xFFDCE8F8)),
      boxShadow: [BoxShadow(color: const Color(0xFF174A8B).withValues(alpha: .09), blurRadius: 24, offset: const Offset(0, 9))],
    ),
    child: child,
  );
}


class OwnerAiSettingsPanel extends StatefulWidget {
  const OwnerAiSettingsPanel({super.key});
  @override State<OwnerAiSettingsPanel> createState() => _OwnerAiSettingsPanelState();
}
class _OwnerAiSettingsPanelState extends State<OwnerAiSettingsPanel> {
  final apiKey = TextEditingController();
  final model = TextEditingController(text: 'openrouter/free');
  final temperature = TextEditingController(text: '0.30');
  final maxTokens = TextEditingController(text: '700');
  bool enabled = false, configured = false, loading = false, saving = false, testing = false;
  String? message;
  Future<Map<String,dynamic>> call(String action,{Map<String,dynamic>? body}) async {
    final session = await _freshSession();
    if (session == null) throw Exception('ابتدا وارد حساب مالک شو');
    final uri = Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=$action');
    final response = body == null
      ? await http.get(uri, headers: {'apikey':supabaseAnonKey,'Authorization':'Bearer ${session.accessToken}'})
      : await http.post(uri, headers: {'apikey':supabaseAnonKey,'Authorization':'Bearer ${session.accessToken}','Content-Type':'application/json'}, body:jsonEncode(body));
    final data = jsonDecode(response.body) as Map<String,dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data['error']?.toString() ?? 'درخواست ناموفق بود');
    }
    return data;
  }
  Future<void> load() async {
    setState(() { loading = true; message = null; });
    try {
      final data = await call('ai-settings');
      final s = data['settings'] as Map<String,dynamic>? ?? {};
      enabled = s['enabled'] == true;
      configured = s['api_key_configured'] == true;
      model.text = s['model']?.toString() ?? 'openrouter/free';
      temperature.text = (s['temperature'] ?? 0.30).toString();
      maxTokens.text = (s['max_tokens'] ?? 700).toString();
    } catch (e) { message = e.toString().replaceFirst('Exception: ',''); }
    if (mounted) setState(() { loading = false; });
  }
  Future<void> save() async {
    final t = double.tryParse(temperature.text.trim());
    final m = int.tryParse(maxTokens.text.trim());
    if (t == null || t < 0 || t > 2 || m == null || m < 32 || m > 4096 || model.text.trim().isEmpty) {
      setState(() => message = 'مدل، دما (۰ تا ۲) و حداکثر توکن (۳۲ تا ۴۰۹۶) را درست وارد کن.');
      return;
    }
    setState(() { saving = true; message = null; });
    try {
      final result = await call('ai-settings-save', body: {
        'enabled': enabled, 'model': model.text.trim(), 'temperature': t,
        'max_tokens': m, 'api_key': apiKey.text.trim(),
      });
      configured = result['api_key_configured'] == true;
      apiKey.clear();
      message = 'تنظیمات با موفقیت ذخیره شد.';
    } catch (e) { message = e.toString().replaceFirst('Exception: ',''); }
    if (mounted) setState(() { saving = false; });
  }
  Future<void> test() async {
    setState(() { testing = true; message = null; });
    try {
      final result = await call('ai-test', body: {});
      message = 'اتصال موفق است؛ مدل پاسخ داد: ${result['model'] ?? model.text.trim()}';
    } catch (e) { message = 'تست اتصال ناموفق: ${e.toString().replaceFirst('Exception: ','')}'; }
    if (mounted) setState(() { testing = false; });
  }
  @override void initState() { super.initState(); load(); }
  @override void dispose() { apiKey.dispose(); model.dispose(); temperature.dispose(); maxTokens.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => GlassPanel(child:Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Row(children:[Icon(Icons.auto_awesome,color:electricBlue),SizedBox(width:8),Expanded(child:Text('تنظیمات هوش مصنوعی راهنما',style:TextStyle(fontSize:17,fontWeight:FontWeight.w900)))]),
      const SizedBox(height:6),
      const Text('کلید OpenRouter به‌صورت رمزنگاری‌شده در بک‌اند ذخیره می‌شود و هرگز به برنامه برگردانده نمی‌شود.',style:TextStyle(color:Color(0xFF536782),height:1.5,fontSize:12)),
      if (loading) const LinearProgressIndicator(),
      SwitchListTile(contentPadding:EdgeInsets.zero,value:enabled,onChanged:loading||saving?null:(v)=>setState(()=>enabled=v),title:Text(enabled?'هوش مصنوعی فعال است':'هوش مصنوعی غیرفعال است')),
      TextField(controller:apiKey,obscureText:true,textDirection:TextDirection.ltr,decoration:InputDecoration(labelText:'OpenRouter API Key',hintText:configured?'کلید ذخیره شده؛ برای تعویض، کلید جدید وارد کن':'sk-or-v1-…',suffixIcon:Icon(configured?Icons.verified_user:Icons.key))),
      Align(alignment:Alignment.centerRight,child:Text(configured?'کلید رمزنگاری‌شده ذخیره شده':'هنوز کلیدی ذخیره نشده',style:TextStyle(fontSize:12,color:configured?Colors.green:Color(0xFF536782)))),
      TextField(controller:model,textDirection:TextDirection.ltr,decoration:const InputDecoration(labelText:'مدل OpenRouter',hintText:'openrouter/free')),
      Row(children:[
        Expanded(child:TextField(controller:temperature,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Temperature (0 تا 2)'))),
        const SizedBox(width:10),
        Expanded(child:TextField(controller:maxTokens,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'حداکثر توکن (32 تا 4096)'))),
      ]),
      const SizedBox(height:10),
      FilledButton.icon(onPressed:saving||loading?null:save,icon:const Icon(Icons.save),label:Text(saving?'در حال ذخیره...':'ذخیره تنظیمات')),
      OutlinedButton.icon(onPressed:testing||loading||!configured?null:test,icon:const Icon(Icons.network_check),label:Text(testing?'در حال آزمایش...':'تست اتصال OpenRouter')),
      TextButton.icon(onPressed:loading||saving?null:load,icon:const Icon(Icons.refresh),label:const Text('بارگذاری دوباره')),
      if (message != null) Padding(padding:const EdgeInsets.only(top:8),child:Text(message!,style:TextStyle(color:message!.contains('موفق')?Colors.green:Color(0xFF1769D2)))),
    ]));
}


class _AdvertiserDraft {
  _AdvertiserDraft({required this.id, required String text, this.enabled = true}) : controller = TextEditingController(text: text);
  final String id; final TextEditingController controller; bool enabled;
  void dispose() => controller.dispose();
}
class OwnerAdvertiserPanel extends StatefulWidget {
  const OwnerAdvertiserPanel({super.key});
  @override State<OwnerAdvertiserPanel> createState() => _OwnerAdvertiserPanelState();
}
class _OwnerAdvertiserPanelState extends State<OwnerAdvertiserPanel> {
  final interval = TextEditingController(text:'30');
  final List<_AdvertiserDraft> messages=[];
  bool enabled=false,loading=false,saving=false;
  String? notice,lastSent,nextSend;
  List<Map<String,dynamic>> logs=[];
  Future<Map<String,dynamic>> call(String action,{Map<String,dynamic>? body}) async {
    final session=await _freshSession();
    if(session==null)throw Exception('ابتدا وارد حساب مالک شو');
    final uri=Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=$action');
    final response=body==null
      ?await http.get(uri,headers:{'apikey':supabaseAnonKey,'Authorization':'Bearer ${session.accessToken}'})
      :await http.post(uri,headers:{'apikey':supabaseAnonKey,'Authorization':'Bearer ${session.accessToken}','Content-Type':'application/json'},body:jsonEncode(body));
    final data=jsonDecode(response.body) as Map<String,dynamic>;
    if(response.statusCode<200||response.statusCode>=300)throw Exception(data['error']?.toString()??'درخواست ناموفق بود');
    return data;
  }
  String fmt(dynamic value){
    if(value==null)return '—';
    final d=DateTime.tryParse(value.toString())?.toLocal(); if(d==null)return '—';
    return '${d.year}/${d.month.toString().padLeft(2,'0')}/${d.day.toString().padLeft(2,'0')} ${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}';
  }
  Future<void> load() async {
    setState(()=>loading=true);
    try{
      final r=await call('advertiser-settings'),s=r['settings'] as Map<String,dynamic>? ?? {};
      enabled=s['enabled']==true; interval.text=(s['interval_minutes']??30).toString();
      for(final m in messages){m.dispose();} messages.clear();
      final loaded=s['messages'] as List? ?? [];
      if(loaded.isEmpty){
        messages.add(_AdvertiserDraft(id:'welcome-a',text:'🔥 NEXUSCRAFT؛ فقط یک سرور ماینکرفت نیست! 🔥\n\n🎮 دنیای ماینکرفت، با امکاناتی فراتر از تصورت!\n\n💎 Nexuscraft با تجربه‌ای متفاوت، امکانات جذاب و جامعه‌ای از پلیرهای ماینکرفت منتظرته!\n\n⚡ ورود به دنیای ماجراجویی 👥 تعامل با پلیرهای دیگر 🛠️ امکانات مدیریتی و سیستمی پیشرفته 🌐 پشتیبانی از نسخه‌های مختلف ماینکرفت\n\nادرس کانالمون! :@NexsusCraft_IR'));
        messages.add(_AdvertiserDraft(id:'welcome-b',text:'اگر هنوز موفق به نصب و خبردار شدن از برنامه نکسوس کرفت نشدید همین حالا از کانال نکسوس کرفت اقدام کنید!\n\n@NexsusCraft_IR'));
      }else{
        for(final raw in loaded){if(raw is Map)messages.add(_AdvertiserDraft(id:raw['id']?.toString()??DateTime.now().microsecondsSinceEpoch.toString(),text:raw['text']?.toString()??'',enabled:raw['enabled']!=false));}
      }
      lastSent=s['last_sent_at']?.toString(); nextSend=s['next_send_at']?.toString();
      logs=(s['logs'] as List? ?? []).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList();
      notice=null;
    }catch(e){notice=e.toString().replaceFirst('Exception: ','');}
    if(mounted)setState(()=>loading=false);
  }
  void add(){setState(()=>messages.add(_AdvertiserDraft(id:DateTime.now().microsecondsSinceEpoch.toString(),text:'پیام تبلیغاتی جدید')));}
  void move(int i,int delta){final n=i+delta;if(n<0||n>=messages.length)return;setState(()=>messages.insert(n,messages.removeAt(i)));}
  Future<void> save() async{
    final mins=int.tryParse(interval.text.trim());
    if(mins==null||mins<1||mins>1440){setState(()=>notice='فاصله ارسال باید بین ۱ تا ۱۴۴۰ دقیقه باشد.');return;}
    if(messages.any((m)=>m.controller.text.trim().isEmpty||m.controller.text.trim().length>2000)){setState(()=>notice='متن پیام باید بین ۱ تا ۲۰۰۰ کاراکتر باشد.');return;}
    if(enabled&&!messages.any((m)=>m.enabled)){setState(()=>notice='حداقل یک پیام را فعال کن.');return;}
    setState(()=>saving=true);
    try{
      await call('advertiser-save',body:{'enabled':enabled,'interval_minutes':mins,'messages':messages.map((m)=>{'id':m.id,'text':m.controller.text.trim(),'enabled':m.enabled}).toList()});
      await load(); if(mounted)setState(()=>notice='تنظیمات ربات ذخیره شد.');
    }catch(e){if(mounted)setState(()=>notice=e.toString().replaceFirst('Exception: ',''));}
    if(mounted)setState(()=>saving=false);
  }
  @override void initState(){super.initState();load();}
  @override void dispose(){interval.dispose();for(final m in messages){m.dispose();}super.dispose();}
  @override Widget build(BuildContext context)=>GlassPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Row(children:[Icon(Icons.campaign,color:electricBlue),SizedBox(width:8),Expanded(child:Text('ربات تبلیغاتی سرور',style:TextStyle(fontSize:17,fontWeight:FontWeight.w900)))]),
    const SizedBox(height:6),
    const Text('ارسال خودکار در چت عمومی سرور توسط پلاگین NexusBridge. ترتیب فهرست، ترتیب چرخش پیام‌هاست.',style:TextStyle(color:Color(0xFF536782),fontSize:12,height:1.5)),
    if(loading)const LinearProgressIndicator(),
    SwitchListTile(contentPadding:EdgeInsets.zero,value:enabled,onChanged:loading||saving?null:(v)=>setState(()=>enabled=v),title:Text(enabled?'ربات روشن است':'ربات خاموش است')),
    TextField(controller:interval,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'فاصله ارسال (دقیقه)',helperText:'پیش‌فرض ۳۰ دقیقه')),
    Row(children:[const Expanded(child:Text('پیام‌ها',style:TextStyle(fontWeight:FontWeight.w800))),TextButton.icon(onPressed:loading||saving?null:add,icon:const Icon(Icons.add),label:const Text('افزودن'))]),
    for(var i=0;i<messages.length;i++)Card(color:const Color(0xFFF4F8FF),child:Padding(padding:const EdgeInsets.all(10),child:Column(children:[
      Row(children:[Text('پیام ${i+1}',style:const TextStyle(fontWeight:FontWeight.w700)),const Spacer(),IconButton(onPressed:i==0?null:()=>move(i,-1),icon:const Icon(Icons.arrow_upward,size:18)),IconButton(onPressed:i==messages.length-1?null:()=>move(i,1),icon:const Icon(Icons.arrow_downward,size:18)),IconButton(onPressed:()=>setState(()=>messages.removeAt(i).dispose()),icon:const Icon(Icons.delete_outline,color:Colors.red))]),
      TextField(controller:messages[i].controller,maxLines:4,minLines:2,maxLength:2000,decoration:const InputDecoration(hintText:'متن پیام')),
      SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,value:messages[i].enabled,onChanged:(v)=>setState(()=>messages[i].enabled=v),title:const Text('فعال در چرخش')),
    ]))),
    FilledButton.icon(onPressed:saving||loading?null:save,icon:const Icon(Icons.save),label:Text(saving?'در حال ذخیره...':'ذخیره تنظیمات')),
    TextButton.icon(onPressed:loading||saving?null:load,icon:const Icon(Icons.refresh),label:const Text('بارگذاری دوباره')),
    Text('آخرین ارسال: ${fmt(lastSent)}',style:const TextStyle(fontSize:12,color:Color(0xFF536782))),
    Text('ارسال بعدی: ${fmt(nextSend)}',style:const TextStyle(fontSize:12,color:Color(0xFF536782))),
    if(logs.isNotEmpty)...[const Text('گزارش ارسال‌ها',style:TextStyle(fontWeight:FontWeight.w800)),...logs.take(5).map((l)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Icon(l['status']=='sent'?Icons.check_circle:Icons.error_outline,color:l['status']=='sent'?Colors.green:Colors.red),title:Text((l['message_text']??'').toString(),maxLines:2,overflow:TextOverflow.ellipsis),subtitle:Text('${fmt(l['sent_at'])} • ${l['detail']??l['status']}')))],
    if(notice!=null)Text(notice!,style:TextStyle(color:notice!.contains('ذخیره شد')?Colors.green:Colors.redAccent)),
  ]));
}
class OwnerControlPanel extends StatefulWidget {
  const OwnerControlPanel({super.key});
  @override State<OwnerControlPanel> createState() => _OwnerControlPanelState();
}
class _OwnerControlPanelState extends State<OwnerControlPanel> {
  final path = TextEditingController(), content = TextEditingController();
  final group = TextEditingController(text: 'nexus_member'), permission = TextEditingController();
  String currentPath = ''; String? message, editingPath;
  List<Map<String,dynamic>> entries = [];
  bool loading = false, saving = false, enabled = true;

  Future<Map<String,dynamic>> request(String action,{Map<String,dynamic>? body,String? commandId}) async {
    final session = await _freshSession();
    if(session==null) throw Exception('ابتدا وارد حساب مالک شو');
    final suffix = commandId == null ? '' : '&id=$commandId';
    final uri = Uri.parse('$supabaseUrl/functions/v1/nexus-control?action=$action$suffix');
    final response = body == null
      ? await http.get(uri,headers:{'apikey':supabaseAnonKey,'Authorization':'Bearer ${session.accessToken}'})
      : await http.post(uri,headers:{'apikey':supabaseAnonKey,'Authorization':'Bearer ${session.accessToken}','Content-Type':'application/json'},body:jsonEncode(body));
    final data=jsonDecode(response.body) as Map<String,dynamic>;
    if(response.statusCode<200||response.statusCode>=300) throw Exception(data['error']?.toString()??'درخواست ناموفق بود');
    return data;
  }
  Future<Map<String,dynamic>> runOp(String operation,Map<String,dynamic> payload) async {
    final queued=await request('owner-admin',body:{'operation':operation,'payload':payload});
    final id=queued['command_id']?.toString();
    if(id==null||id.isEmpty) throw Exception('فرمان در صف ثبت نشد');
    for(var i=0;i<35;i++){
      await Future.delayed(const Duration(seconds:2));
      final status=await request('owner-admin-status',commandId:id);
      final cmd=status['command'] as Map<String,dynamic>? ?? {};
      if(cmd['status']=='completed'){
        final result=cmd['result'] as Map<String,dynamic>? ?? {};
        if(result['ok']!=true) throw Exception(result['error']?.toString()??'اجرای عملیات ناموفق بود');
        return result;
      }
      if(cmd['status']=='failed'||cmd['status']=='expired') throw Exception('عملیات ${cmd['status']}');
    }
    throw Exception('عملیات هنوز در صف است؛ برای بررسی دوباره تازه‌سازی کن');
  }
  Future<void> loadFiles([String? next]) async {
    setState(()=>loading=true);
    try{
      final result=await runOp('file_list',{'path':next??currentPath});
      final data=result['data'] as Map<String,dynamic>? ?? {};
      entries=(data['entries'] as List? ?? []).cast<Map<String,dynamic>>();
      currentPath=data['path']?.toString()??'';
      path.text=currentPath; message=null;
    }catch(e){message=e.toString().replaceFirst('Exception: ','');}
    if(mounted)setState(()=>loading=false);
  }
  Future<void> openFile(String file) async {
    setState(()=>loading=true);
    try{
      final result=await runOp('file_read',{'path':file});
      final data=result['data'] as Map<String,dynamic>? ?? {};
      editingPath=data['path']?.toString()??file;
      content.text=data['content']?.toString()??''; message=null;
    }catch(e){message=e.toString().replaceFirst('Exception: ','');}
    if(mounted)setState(()=>loading=false);
  }
  Future<void> saveFile() async {
    if(editingPath==null)return;
    setState(()=>saving=true);
    try{await runOp('file_write',{'path':editingPath,'content':content.text});message='ذخیره شد؛ نسخه پشتیبان ساخته شد.';await loadFiles();}
    catch(e){message=e.toString().replaceFirst('Exception: ','');}
    if(mounted)setState(()=>saving=false);
  }
  Future<void> deleteFile(String file) async {
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حذف فایل؟'),content:Text('حذف $file? یک نسخه پشتیبان ساخته می‌شود.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('لغو')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حذف'))]));
    if(ok!=true)return;
    setState(()=>loading=true);
    try{await runOp('file_delete',{'path':file});message='حذف شد؛ نسخه پشتیبان ساخته شد.';if(editingPath==file){editingPath=null;content.clear();}await loadFiles();}
    catch(e){message=e.toString().replaceFirst('Exception: ','');}
    if(mounted)setState(()=>loading=false);
  }
  Future<void> applyPermission() async {
    setState(()=>saving=true);
    try{
      await runOp('permission_toggle',{'group':group.text.trim(),'permission':permission.text.trim(),'enabled':enabled});
      message='مجوز روی سرور به‌روزرسانی شد.';
    }catch(e){message=e.toString().replaceFirst('Exception: ','');}
    if(mounted)setState(()=>saving=false);
  }
  @override void initState(){super.initState();loadFiles('');}
  @override void dispose(){path.dispose();content.dispose();group.dispose();permission.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Text('مرکز کنترل مالک',style:TextStyle(fontSize:20,fontWeight:FontWeight.w900,letterSpacing:1)),
    const Text('مدیریت زنده فایل‌های سرور و مجوزهای LuckPerms',style:TextStyle(color:Color(0xFF536782))),
    const SizedBox(height:12),
    GlassPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('مدیریت فایل‌ها',style:TextStyle(fontWeight:FontWeight.w900)),
      Row(children:[Expanded(child:TextField(controller:path,textDirection:TextDirection.ltr,decoration:const InputDecoration(labelText:'مسیر داخل سرور'))),IconButton(onPressed:loading?null:()=>loadFiles(path.text.trim()),icon:const Icon(Icons.refresh))]),
      Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:loading?null:() async {final name=TextEditingController();final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('ساخت فایل'),content:TextField(controller:name,textDirection:TextDirection.ltr,decoration:const InputDecoration(labelText:'مسیر نسبی فایل')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('لغو')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('ساخت'))]));if(ok==true&&name.text.trim().isNotEmpty){final full=currentPath.isEmpty?name.text.trim():'$currentPath/${name.text.trim()}';try{await runOp('file_write',{'path':full,'content':''});await loadFiles(currentPath);message='File created.';}catch(e){setState(()=>message=e.toString().replaceFirst('Exception: ',''));}}name.dispose();},icon:const Icon(Icons.add),label:const Text('فایل جدید'))),
      if(currentPath.isNotEmpty)TextButton.icon(onPressed:(){final parts=currentPath.split('/')..removeLast();loadFiles(parts.join('/'));},icon:const Icon(Icons.arrow_upward),label:const Text('پوشه بالاتر')),
      if(loading)const LinearProgressIndicator(),
      ...entries.map((e){
        final name=e['name']?.toString()??'', full=currentPath.isEmpty?name:'$currentPath/$name', dir=e['directory']==true;
        return ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Icon(dir?Icons.folder:Icons.description,color:electricBlue),title:Text(name),subtitle:Text(dir?'پوشه':'${e['size']??0} بایت'),onTap:loading?null:()=>dir?loadFiles(full):openFile(full),trailing:dir?const Icon(Icons.chevron_right):IconButton(onPressed:()=>deleteFile(full),icon:const Icon(Icons.delete_outline,color:Colors.redAccent)));
      }),
      if(entries.isEmpty&&!loading)const Text('پوشه خالی است یا دسترسی در دسترس نیست.'),
      if(editingPath!=null)...[
        Text('ویرایش: $editingPath',style:const TextStyle(fontWeight:FontWeight.bold)),
        TextField(controller:content,minLines:7,maxLines:14,textDirection:TextDirection.ltr,style:const TextStyle(fontFamily:'monospace'),decoration:const InputDecoration(border:OutlineInputBorder())),
        FilledButton.icon(onPressed:saving?null:saveFile,icon:const Icon(Icons.save),label:Text(saving?'در حال ذخیره...':'ذخیره فایل')),
      ]
    ])),
    const SizedBox(height:12),
    GlassPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('مدیریت دسترسی‌ها',style:TextStyle(fontWeight:FontWeight.w900)),
      TextField(controller:group,textDirection:TextDirection.ltr,decoration:const InputDecoration(labelText:'گروه تحت مدیریت (nexus_...)')),
      TextField(controller:permission,textDirection:TextDirection.ltr,decoration:const InputDecoration(labelText:'شناسه مجوز')),
      SwitchListTile(contentPadding:EdgeInsets.zero,value:enabled,onChanged:saving?null:(v)=>setState(()=>enabled=v),title:Text(enabled?'روشن — مجوز داده شده':'خاموش — مجوز برداشته شده')),
      FilledButton(onPressed:saving?null:applyPermission,child:Text(saving?'در حال ثبت...':'ثبت مجوز')),
      const Text('فقط گروه‌های رزروشده nexus_* قابل مدیریت هستند.',style:TextStyle(fontSize:12,color:Color(0xFF536782))),
    ])),
    const SizedBox(height:12),
    const OwnerAdvertiserPanel(),
    const SizedBox(height:12),
    const OwnerAiSettingsPanel(),
    if(message!=null)Padding(padding:const EdgeInsets.only(top:10),child:Text(message!,style:const TextStyle(color:Color(0xFF8DBBFF)))),
  ]);
}
