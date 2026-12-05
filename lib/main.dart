import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

const navy = Color(0xFF071A46);
const deepBlue = Color(0xFF123B83);
const electricBlue = Color(0xFF398BFF);
const panelBlue = Color(0xFF102D65);
const paleBlue = Color(0xFFEAF2FF);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty) {
    await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
  }
  runApp(const NexusCraftApp());
}

bool get hasSupabase => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

class NexusCraftApp extends StatelessWidget {
  const NexusCraftApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Nexus Craft Controller',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: navy,
      colorScheme: ColorScheme.fromSeed(seedColor: electricBlue, brightness: Brightness.dark, surface: panelBlue),
      useMaterial3: true,
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: Colors.white.withValues(alpha: .07),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: Colors.white.withValues(alpha: .12))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: Colors.white.withValues(alpha: .12))),
      ),
    ),
    home: const AuthGate(),
  );
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) {
    if (!hasSupabase) return const SetupNotice();
    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) => Supabase.instance.client.auth.currentSession == null
        ? const AuthPage() : const HomeShell(),
    );
  }
}

class SetupNotice extends StatelessWidget {
  const SetupNotice({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(child: Padding(padding: EdgeInsets.all(28), child: GlassPanel(child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.hub_rounded, size: 54, color: electricBlue),
        SizedBox(height: 16), Text('NEXUS CRAFT', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
        SizedBox(height: 8), Text('برای اتصال، SUPABASE_URL و SUPABASE_ANON_KEY را هنگام اجرا تنظیم کنید.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
      ],
    )))),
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
  Future<void> submit() async {
    setState(() { busy = true; error = null; });
    try {
      final auth = Supabase.instance.client.auth;
      if (register) {
        await auth.signUp(email: email.text.trim(), password: password.text);
      } else {
        await auth.signInWithPassword(email: email.text.trim(), password: password.text);
      }
    } on AuthException catch (e) { setState(() => error = e.message); }
      catch (_) { setState(() => error = 'اتصال برقرار نشد. تنظیمات پروژه را بررسی کنید.'); }
    if (mounted) setState(() => busy = false);
  }
  @override
  void dispose() { email.dispose(); password.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Container(
      decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF123B83), navy, Color(0xFF030B20)])),
      child: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(22), child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460), child: GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.hub_rounded, size: 58, color: Color(0xFF7DB5FF)),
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
          const SizedBox(height: 18),
          FilledButton(onPressed: busy ? null : submit, style: FilledButton.styleFrom(backgroundColor: electricBlue, padding: const EdgeInsets.symmetric(vertical: 16)), child: Text(busy ? 'لطفاً صبر کن...' : register ? 'ثبت‌نام' : 'ورود')),
          TextButton(onPressed: () => setState(() { register = !register; error = null; }), child: Text(register ? 'حساب داری؟ ورود' : 'حساب نداری؟ ثبت‌نام کن')),
        ])),
      )))),
    ),
  );
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override State<HomeShell> createState() => _HomeShellState();
}
class _HomeShellState extends State<HomeShell> {
  int index = 0;
  final pages = const [DashboardPage(), FriendsPage(), MessagesPage(), ProfilePage()];
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: IndexedStack(index: index, children: pages)),
    bottomNavigationBar: NavigationBar(
      backgroundColor: const Color(0xFF091D4A), indicatorColor: electricBlue.withValues(alpha: .25),
      selectedIndex: index, onDestinationSelected: (v) => setState(() => index = v),
      destinations: const [
        NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'خانه'),
        NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'دوستان'),
        NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat), label: 'پیام‌ها'),
        NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'پروفایل'),
      ],
    ),
  );
}

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(18), children: [
    Row(children: [const Icon(Icons.hub_rounded, color: electricBlue, size: 32), const SizedBox(width: 10), const Expanded(child: Text('NEXUS CRAFT', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 1.4))), IconButton(onPressed: () async => Supabase.instance.client.auth.signOut(), icon: const Icon(Icons.logout))]),
    const SizedBox(height: 18),
    const Text('داشبورد سرور', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
    const SizedBox(height: 14),
    const GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('TEHRAN GAMING', style: TextStyle(color: Color(0xFF9FC7FF), letterSpacing: 2, fontSize: 12)),
      SizedBox(height: 8), Text('Nexuscraft', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
      SizedBox(height: 6), SelectableText('nexuscraft.tgmc.ir', style: TextStyle(color: Colors.white70)),
      SizedBox(height: 16), Row(children: [Icon(Icons.info_outline, color: Colors.amber), SizedBox(width: 8), Expanded(child: Text('وضعیت زنده سرور پس از راه‌اندازی اتصال بررسی می‌شود.', style: TextStyle(color: Colors.white70)))]),
    ])),
    const SizedBox(height: 14),
    Row(children: const [Expanded(child: StatCard(icon: Icons.people_alt_outlined, title: 'بازیکنان', value: '—')), SizedBox(width: 12), Expanded(child: StatCard(icon: Icons.wifi_tethering, title: 'وضعیت', value: 'نامشخص'))]),
    const SizedBox(height: 18),
    const Text('دسترسی سریع', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
    const SizedBox(height: 12),
    const Row(children: [Expanded(child: QuickCard(icon: Icons.people, title: 'دوستان')), SizedBox(width: 10), Expanded(child: QuickCard(icon: Icons.forum, title: 'گفتگوها')), SizedBox(width: 10), Expanded(child: QuickCard(icon: Icons.palette, title: 'اسکین‌ها'))]),
  ]);
}

class StatCard extends StatelessWidget {
  final IconData icon; final String title, value;
  const StatCard({super.key, required this.icon, required this.title, required this.value});
  @override Widget build(BuildContext context) => GlassPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, color: const Color(0xFF8DBBFF)), const SizedBox(height: 10), Text(value, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold)), Text(title, style: const TextStyle(color: Colors.white60))]));
}
class QuickCard extends StatelessWidget {
  final IconData icon; final String title;
  const QuickCard({super.key, required this.icon, required this.title});
  @override Widget build(BuildContext context) => GlassPanel(child: Column(children: [Icon(icon, color: const Color(0xFF8DBBFF), size: 27), const SizedBox(height: 8), Text(title, style: const TextStyle(fontSize: 12))]));
}
class FriendsPage extends StatelessWidget {
  const FriendsPage({super.key});
  @override Widget build(BuildContext context) => const PlaceholderPage(icon: Icons.people_alt_outlined, title: 'دوستان', subtitle: 'درخواست‌های دوستی و فهرست دوستان اینجا نمایش داده می‌شود.');
}
class MessagesPage extends StatelessWidget {
  const MessagesPage({super.key});
  @override Widget build(BuildContext context) => const PlaceholderPage(icon: Icons.forum_outlined, title: 'پیام‌های خصوصی', subtitle: 'گفتگوهای خصوصی و پیام‌های جدید اینجا قرار می‌گیرند.');
}
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});
  @override Widget build(BuildContext context) => PlaceholderPage(icon: Icons.person_outline, title: 'پروفایل', subtitle: Supabase.instance.client.auth.currentUser?.email ?? 'کاربر');
}
class PlaceholderPage extends StatelessWidget {
  final IconData icon; final String title, subtitle;
  const PlaceholderPage({super.key, required this.icon, required this.title, required this.subtitle});
  @override Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(24), child: GlassPanel(child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 48, color: const Color(0xFF8DBBFF)), const SizedBox(height: 12), Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)), const SizedBox(height: 8), Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60))]))));
}

class GlassPanel extends StatelessWidget {
  final Widget child;
  const GlassPanel({super.key, required this.child});
  @override Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .075),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Colors.white.withValues(alpha: .13)),
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .18), blurRadius: 24, offset: const Offset(0, 10))],
    ),
    child: child,
  );
}
