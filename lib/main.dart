// ignore_for_file: use_build_context_synchronously, deprecated_member_use
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const VeloApp());

const bg = Color(0xFF05070A);
const card = Color(0xFF11161D);
const cyan = Color(0xFF2DE2FF);
const violet = Color(0xFF7B5CFF);
const ink = Color(0xFFF5F7FA);
const muted = Color(0xFF9AA7B4);

class Country {
  final String code, name, city, flag, server;
  const Country(this.code, this.name, this.city, this.flag, this.server);
}

const countries = <Country>[
  Country('SG', 'Singapore', 'Marina Bay', '🇸🇬', 'SG-02'),
  Country('GB', 'United Kingdom', 'London', '🇬🇧', 'UK-01'),
  Country('US', 'United States', 'New York', '🇺🇸', 'US-04'),
  Country('JP', 'Japan', 'Tokyo', '🇯🇵', 'JP-01'),
  Country('DE', 'Germany', 'Frankfurt', '🇩🇪', 'DE-02'),
  Country('NL', 'Netherlands', 'Amsterdam', '🇳🇱', 'NL-01'),
  Country('CA', 'Canada', 'Toronto', '🇨🇦', 'CA-01'),
  Country('FR', 'France', 'Paris', '🇫🇷', 'FR-01'),
  Country('PL', 'Poland', 'Warsaw', '🇵🇱', 'PL-01'),
  Country('ES', 'Spain', 'Madrid', '🇪🇸', 'ES-01'),
];

class VeloApp extends StatelessWidget {
  const VeloApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'VeloVPN',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true).copyWith(
          scaffoldBackgroundColor: bg,
          colorScheme: const ColorScheme.dark(
              primary: cyan, secondary: violet, surface: card),
        ),
        home: const Home(),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with SingleTickerProviderStateMixin {
  static const ch = MethodChannel('velo/vpn');
  int tab = 0;
  Country sel = countries.first;
  bool connected = false, busy = false, hasConfig = false;
  String? endpoint;
  DateTime? since;
  Duration elapsed = Duration.zero;
  double downMbps = 0, upMbps = 0;
  int? lastRx, lastTx;
  DateTime? lastSample;
  Timer? timer;
  Set<String> favs = {}, configured = {};
  List<String> recent = [];
  bool notif = true, killSwitch = false;
  String provisionUrl = '';
  String filter = 'All', query = '';
  late final AnimationController pulse =
      AnimationController(vsync: this, duration: const Duration(seconds: 3))
        ..repeat(reverse: true);

  @override
  void initState() {
    super.initState();
    _load();
    timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    timer?.cancel();
    pulse.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      favs = (p.getStringList('favs') ?? []).toSet();
      recent = p.getStringList('recent') ?? [];
      notif = p.getBool('notif') ?? true;
      killSwitch = p.getBool('kill') ?? false;
      provisionUrl = p.getString('provisionUrl') ?? '';
      final code = p.getString('country') ?? 'SG';
      sel = countries.firstWhere((c) => c.code == code,
          orElse: () => countries.first);
    });
    await _refreshAll();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('favs', favs.toList());
    await p.setStringList('recent', recent);
    await p.setBool('notif', notif);
    await p.setBool('kill', killSwitch);
    await p.setString('provisionUrl', provisionUrl);
    await p.setString('country', sel.code);
  }

  Future<Map?> _call(String m, [Map<String, Object?>? a]) async {
    try {
      return await ch.invokeMapMethod<String, Object?>(m, a);
    } on PlatformException catch (e) {
      _msg(e.message ?? 'VPN error');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _refreshAll() async {
    final found = <String>{};
    for (final c in countries) {
      final s = await _call('status', {'account': c.code});
      if (s?['hasConfig'] == true) found.add(c.code);
      if (c.code == sel.code && s != null) _apply(s);
    }
    if (mounted) setState(() => configured = found);
  }

  void _apply(Map s) {
    final was = connected;
    connected = s['connected'] == true;
    hasConfig = s['hasConfig'] == true;
    endpoint = s['endpoint'] as String?;
    if (connected && !was) since = DateTime.now();
    if (!connected) {
      since = null;
      elapsed = Duration.zero;
      downMbps = upMbps = 0;
    }
    final rx = (s['rxBytes'] as num?)?.toInt();
    final tx = (s['txBytes'] as num?)?.toInt();
    final now = DateTime.now();
    if (connected && rx != null && tx != null && lastRx != null &&
        lastSample != null) {
      final secs = now.difference(lastSample!).inMilliseconds / 1000;
      if (secs > 0) {
        downMbps = math.max(0, (rx - lastRx!) * 8 / secs / 1e6);
        upMbps = math.max(0, (tx - lastTx!) * 8 / secs / 1e6);
      }
    }
    lastRx = rx;
    lastTx = tx;
    lastSample = now;
  }

  Future<void> _tick() async {
    if (since != null && mounted) {
      setState(() => elapsed = DateTime.now().difference(since!));
    }
    if (connected) {
      final s = await _call('status', {'account': sel.code});
      if (s != null && mounted) setState(() => _apply(s));
    }
  }

  void _msg(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));
  }

  /// One-tap connect. If this country has no server config yet, try the
  /// owner's provisioning URL first (per-device config), else explain
  /// honestly that a server must be added once in Profile.
  Future<void> _toggle() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (connected) {
        final s = await _call('disconnect', {'account': sel.code});
        if (s != null && mounted) setState(() => _apply(s));
        return;
      }
      var s = await _call('status', {'account': sel.code});
      if (s?['hasConfig'] != true && provisionUrl.trim().isNotEmpty) {
        s = await _provision();
      }
      if (s?['hasConfig'] != true) {
        _msg('এই দেশের server এখনো যোগ হয়নি — Profile → Server setup থেকে একবার যোগ করো।');
        if (mounted) setState(() => tab = 3);
        return;
      }
      s = await _call('connect', {'account': sel.code});
      if (s != null && mounted) {
        final r = s;
        setState(() => _apply(r));
        if (connected) {
          recent = [sel.code, ...recent.where((e) => e != sel.code)].take(5).toList();
          await _save();
        }
      }
    } finally {
      if (mounted) setState(() => busy = false);
      _refreshAll();
    }
  }

  Future<Map?> _provision() async {
    try {
      final base = provisionUrl.trim().replaceAll(RegExp(r'/$'), '');
      final uri = Uri.parse('$base/config?country=${sel.code}');
      final r = await http.get(uri).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200 || !r.body.contains('[Interface]')) {
        _msg('Server থেকে config আসেনি (${r.statusCode})');
        return null;
      }
      return await _call('saveConfig', {'account': sel.code, 'config': r.body});
    } catch (e) {
      _msg('Server-এ যোগাযোগ হয়নি');
      return null;
    }
  }

  String get clock {
    final d = elapsed;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  }

  BoxDecoration glass({bool glow = false}) => BoxDecoration(
        color: card.withValues(alpha: .72),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
            color: glow ? cyan.withValues(alpha: .55) : Colors.white.withValues(alpha: .09)),
        boxShadow: glow
            ? [BoxShadow(color: cyan.withValues(alpha: .18), blurRadius: 24)]
            : null,
      );

  @override
  Widget build(BuildContext context) {
    final pages = [_homePage(), _locationsPage(), _speedPage(), _profilePage()];
    return Scaffold(
      body: Stack(children: [
        const Positioned.fill(child: _Backdrop()),
        SafeArea(child: pages[tab]),
      ]),
      bottomNavigationBar: Container(
        margin: const EdgeInsets.fromLTRB(18, 0, 18, 14),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: glass(),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            Expanded(child: _nav(0, Icons.home_rounded, 'Home')),
            Expanded(child: _nav(1, Icons.public_rounded, 'Locations')),
            Expanded(child: _nav(2, Icons.speed_rounded, 'Speed')),
            Expanded(child: _nav(3, Icons.person_rounded, 'Profile')),
          ],
        ),
      ),
    );
  }

  Widget _nav(int i, IconData icon, String label) {
    final on = tab == i;
    return InkWell(
      onTap: () => setState(() => tab = i),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        decoration: on
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cyan.withValues(alpha: .5)),
                color: cyan.withValues(alpha: .08))
            : null,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: on ? cyan : muted, size: 22),
          FittedBox(fit: BoxFit.scaleDown,
              child: Text(label,
                  style: TextStyle(color: on ? cyan : muted, fontSize: 11))),
        ]),
      ),
    );
  }

  Widget _homePage() => ListView(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
        children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: glass(),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.shield_outlined, size: 17, color: ink),
                SizedBox(width: 7),
                Text('No Logs', style: TextStyle(fontWeight: FontWeight.w600)),
              ]),
            ),
            const Spacer(),
            Container(
              width: 44, height: 44,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [cyan, violet]),
              ),
              child: const Center(
                  child: Text('N',
                      style: TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 20, color: bg))),
            ),
          ]),
          const SizedBox(height: 26),
          const Text('Current Location', style: TextStyle(color: muted)),
          const SizedBox(height: 4),
          Row(children: [
            Text(sel.flag, style: const TextStyle(fontSize: 30)),
            const SizedBox(width: 10),
            Expanded(child: FittedBox(
                fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                child: Text(sel.name,
                    style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800)))),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            Flexible(child: Text('${sel.city}  •  ${sel.server}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted))),
            const SizedBox(width: 10),
            Container(width: 8, height: 8,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: connected ? const Color(0xFF2EFF8B) : muted)),
            const SizedBox(width: 5),
            Text(connected ? 'Connected' : 'Not connected',
                style: TextStyle(
                    color: connected ? cyan : muted,
                    fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 22),
          Center(child: _orb()),
          const SizedBox(height: 18),
          Center(
              child: Text(connected ? 'Connected' : 'Tap to connect',
                  style: const TextStyle(fontSize: 17, color: ink))),
          Center(
              child: Text(clock,
                  style: const TextStyle(
                      fontSize: 38, fontWeight: FontWeight.w300, letterSpacing: 1))),
          const Center(
              child: Text('SESSION TIME',
                  style: TextStyle(color: muted, fontSize: 11, letterSpacing: 2))),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: _stat(Icons.schedule_rounded, 'Timer', clock, 'Session')),
            const SizedBox(width: 10),
            Expanded(child: _stat(Icons.arrow_downward_rounded, 'Download',
                connected ? downMbps.toStringAsFixed(1) : '—', 'Mbps')),
            const SizedBox(width: 10),
            Expanded(child: _stat(Icons.arrow_upward_rounded, 'Upload',
                connected ? upMbps.toStringAsFixed(1) : '—', 'Mbps')),
          ]),
          const SizedBox(height: 14),
          InkWell(
            onTap: () => setState(() => tab = 1),
            borderRadius: BorderRadius.circular(22),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: glass(glow: configured.contains(sel.code)),
              child: Row(children: [
                Text(sel.flag, style: const TextStyle(fontSize: 26)),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(sel.name,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w700)),
                      Text(
                          configured.contains(sel.code)
                              ? 'Server ready • ${sel.server}'
                              : 'Server যোগ হয়নি • ${sel.server}',
                          style: const TextStyle(color: muted, fontSize: 12)),
                    ])),
                const Icon(Icons.chevron_right, color: muted),
              ]),
            ),
          ),
        ],
      );

  Widget _orb() => AnimatedBuilder(
        animation: pulse,
        builder: (_, _) {
          final t = pulse.value;
          return GestureDetector(
            onTap: _toggle,
            child: Container(
              width: 238, height: 238,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  const Color(0xFF1B2A3A),
                  bg,
                ]),
                border: Border.all(
                    color: (connected ? cyan : violet)
                        .withValues(alpha: .55 + .35 * t),
                    width: 2.5),
                boxShadow: [
                  BoxShadow(
                      color: cyan.withValues(alpha: .25 + .2 * t),
                      blurRadius: 46, spreadRadius: 4),
                  BoxShadow(
                      color: violet.withValues(alpha: .28),
                      blurRadius: 70, spreadRadius: 10),
                ],
              ),
              child: Container(
                margin: const EdgeInsets.all(26),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(
                      center: Alignment(-.4, -.5),
                      colors: [Color(0xFF2A3D55), Color(0xFF0A1018)]),
                  border: Border.all(color: Colors.white.withValues(alpha: .14)),
                ),
                child: busy
                    ? const Center(
                        child: CircularProgressIndicator(color: cyan))
                    : Icon(Icons.power_settings_new_rounded,
                        size: 84,
                        color: connected ? cyan : ink,
                        shadows: [
                          Shadow(
                              color: cyan.withValues(alpha: .8), blurRadius: 24)
                        ]),
              ),
            ),
          );
        },
      );

  Widget _stat(IconData icon, String label, String value, String sub) =>
      Container(
        padding: const EdgeInsets.all(13),
        decoration: glass(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 19, color: cyan),
          const SizedBox(height: 8),
          Text(label, style: const TextStyle(color: muted, fontSize: 12)),
          Text(value,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          Text(sub, style: const TextStyle(color: cyan, fontSize: 11)),
        ]),
      );

  Widget _locationsPage() {
    var list = countries.where((c) =>
        c.name.toLowerCase().contains(query.toLowerCase()) ||
        c.city.toLowerCase().contains(query.toLowerCase()));
    if (filter == 'Favorites') list = list.where((c) => favs.contains(c.code));
    if (filter == 'Recent') list = list.where((c) => recent.contains(c.code));
    if (filter == 'Ready') list = list.where((c) => configured.contains(c.code));
    final items = list.toList();
    return ListView(padding: const EdgeInsets.fromLTRB(22, 16, 22, 24), children: [
      const Text('Locations',
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
      const SizedBox(height: 14),
      TextField(
        onChanged: (v) => setState(() => query = v),
        decoration: InputDecoration(
          hintText: 'Search country or city',
          prefixIcon: const Icon(Icons.search, color: muted),
          filled: true, fillColor: card.withValues(alpha: .8),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none),
        ),
      ),
      const SizedBox(height: 14),
      Wrap(spacing: 8, children: [
        for (final f in ['All', 'Ready', 'Favorites', 'Recent'])
          ChoiceChip(
            label: Text(f),
            selected: filter == f,
            selectedColor: cyan,
            labelStyle:
                TextStyle(color: filter == f ? bg : ink, fontWeight: FontWeight.w600),
            backgroundColor: card,
            onSelected: (_) => setState(() => filter = f),
          ),
      ]),
      const SizedBox(height: 18),
      const Text('RECOMMENDED',
          style: TextStyle(color: muted, fontSize: 11, letterSpacing: 2)),
      const SizedBox(height: 10),
      if (items.isEmpty)
        const Padding(
            padding: EdgeInsets.all(24),
            child: Text('কিছু পাওয়া যায়নি', style: TextStyle(color: muted))),
      for (final c in items) ...[
        InkWell(
          onTap: () async {
            setState(() => sel = c);
            await _save();
            final s = await _call('status', {'account': c.code});
            if (s != null && mounted) setState(() => _apply(s));
            setState(() => tab = 0);
          },
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.all(15),
            decoration: glass(glow: c.code == sel.code),
            child: Row(children: [
              Text(c.flag, style: const TextStyle(fontSize: 26)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Row(children: [
                      Flexible(child: Text(c.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700))),
                      if (configured.contains(c.code)) ...[
                        const SizedBox(width: 6),
                        const Icon(Icons.verified, size: 15, color: cyan),
                      ],
                    ]),
                    Text('${c.city} • ${c.server}',
                        style: const TextStyle(color: muted, fontSize: 12)),
                  ])),
              Text(configured.contains(c.code) ? 'Ready' : 'No server',
                  style: TextStyle(
                      color: configured.contains(c.code) ? cyan : muted,
                      fontSize: 12, fontWeight: FontWeight.w600)),
              IconButton(
                icon: Icon(
                    favs.contains(c.code)
                        ? Icons.favorite
                        : Icons.favorite_border,
                    color: favs.contains(c.code) ? cyan : muted, size: 20),
                onPressed: () async {
                  setState(() => favs.contains(c.code)
                      ? favs.remove(c.code)
                      : favs.add(c.code));
                  await _save();
                },
              ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
      ],
    ]);
  }

  Widget _speedPage() => ListView(
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
        children: [
          Row(children: [
            const Text('Connection',
                style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
            const Spacer(),
            IconButton(
                icon: const Icon(Icons.notifications_none_rounded),
                onPressed: () => _msg(notif
                    ? 'Notifications ON আছে'
                    : 'Notifications OFF আছে — Profile থেকে ON করো')),
          ]),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: glass(glow: connected),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Session Timer', style: TextStyle(color: muted)),
              Text(clock,
                  style: const TextStyle(
                      fontSize: 46, fontWeight: FontWeight.w300)),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: connected ? (elapsed.inSeconds % 3600) / 3600 : 0,
                  minHeight: 6, color: cyan,
                  backgroundColor: Colors.white.withValues(alpha: .1),
                ),
              ),
              const SizedBox(height: 8),
              Text(connected ? '${sel.flag} ${sel.name} • ${sel.city}' : 'Not connected',
                  style: const TextStyle(color: muted)),
            ]),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: _bigStat(Icons.arrow_downward, 'DOWNLOAD', downMbps, cyan)),
            const SizedBox(width: 12),
            Expanded(child: _bigStat(Icons.arrow_upward, 'UPLOAD', upMbps, violet)),
          ]),
          const SizedBox(height: 14),
          _row(Icons.shield_outlined, 'Protocol', 'WireGuard®'),
          _row(Icons.lock_outline, 'Server',
              endpoint ?? (configured.contains(sel.code) ? sel.server : 'যোগ হয়নি')),
          _row(Icons.public, 'DNS', connected ? 'Protected' : '—'),
          const SizedBox(height: 8),
          const Text('Speed ফোনের আসল traffic থেকে মাপা হয়, connected থাকলেই দেখাবে।',
              style: TextStyle(color: muted, fontSize: 12)),
        ],
      );

  Widget _bigStat(IconData i, String label, double v, Color c) => Container(
        padding: const EdgeInsets.all(18),
        decoration: glass(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(i, size: 16, color: c),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(color: muted, fontSize: 11)),
          ]),
          const SizedBox(height: 10),
          Text(connected ? v.toStringAsFixed(1) : '—',
              style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700)),
          const Text('Mbps', style: TextStyle(color: muted)),
          const SizedBox(height: 10),
          SizedBox(height: 34, child: CustomPaint(
              painter: _Spark(c, connected ? v : 0), size: Size.infinite)),
        ]),
      );

  Widget _row(IconData i, String label, String value) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(16),
        decoration: glass(),
        child: Row(children: [
          Icon(i, color: muted, size: 20),
          const SizedBox(width: 12),
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          const Spacer(),
          Flexible(
              child: Text(value,
                  textAlign: TextAlign.end,
                  style: const TextStyle(color: cyan))),
        ]),
      );

  Widget _profilePage() => ListView(
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
        children: [
          const Text('Profile',
              style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: glass(),
            child: Row(children: [
              Container(
                width: 52, height: 52,
                decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [cyan, violet])),
                child: const Center(
                    child: Text('N',
                        style: TextStyle(
                            fontSize: 24, fontWeight: FontWeight.w800, color: bg))),
              ),
              const SizedBox(width: 14),
              const Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('VeloVPN',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w800)),
                    Text('Completely free • ✦ Asif ✦',
                        style: TextStyle(color: muted)),
                  ])),
            ]),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: glass(glow: true),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Server setup',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              const Text(
                  'User শুধু Connect চাপবে — তার জন্য পিছনে নিজের server লাগবে। '
                  'Server তৈরি হলে তার provisioning URL এখানে বসাও, তাহলে প্রতিটা ফোন নিজে config নিয়ে one-tap connect হবে। '
                  'অথবা এখনই দেশ বেছে একবার .conf import করে test করো।',
                  style: TextStyle(color: muted, height: 1.45)),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: provisionUrl,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  hintText: 'https://your-server.example',
                  filled: true, fillColor: bg.withValues(alpha: .6),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none),
                ),
                onFieldSubmitted: (v) async {
                  setState(() => provisionUrl = v.trim());
                  await _save();
                  _msg('Provisioning URL সেভ হয়েছে');
                },
              ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                    child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: cyan, foregroundColor: bg),
                  icon: const Icon(Icons.upload_file),
                  label: Text('${sel.flag} ${sel.name} .conf import'),
                  onPressed: () async {
                    final s = await _call('importConfig', {'account': sel.code});
                    if (s != null && mounted) {
                      setState(() => _apply(s));
                      _refreshAll();
                      if (s['hasConfig'] == true) _msg('Server config সেভ হয়েছে ✅');
                    }
                  },
                )),
              ]),
              if (configured.contains(sel.code))
                TextButton.icon(
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  label: const Text('এই দেশের config মুছো',
                      style: TextStyle(color: Colors.redAccent)),
                  onPressed: () async {
                    await _call('deleteConfig', {'account': sel.code});
                    _refreshAll();
                  },
                ),
            ]),
          ),
          const SizedBox(height: 14),
          _toggleRow(Icons.notifications_none, 'Notifications', notif, (v) async {
            setState(() => notif = v);
            await _save();
          }),
          _toggleRow(Icons.fingerprint, 'Kill Switch', killSwitch, (v) async {
            setState(() => killSwitch = v);
            await _save();
            if (v) {
              _msg('Android VPN settings-এ "Always-on VPN" চালু করো');
              await _call('openSettings');
            }
          }),
          _row(Icons.dark_mode_outlined, 'Appearance', 'Dark'),
          InkWell(
            onTap: () => _privacyDialog(),
            child: _row(Icons.description_outlined, 'Privacy Policy', '›'),
          ),
          InkWell(
            onTap: () => _msg('Support: Telegram @Asif_129090'),
            child: _row(Icons.help_outline, 'Support', '›'),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: glass(),
            child: const Row(children: [
              Icon(Icons.verified_user_outlined, color: cyan),
              SizedBox(width: 10),
              Text('Secure. Fast. Private.',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              Spacer(),
              Icon(Icons.circle, size: 9, color: cyan),
            ]),
          ),
          const SizedBox(height: 12),
          const Center(
              child: Text('VeloVPN v1.0.0 • Developer: ✦ Asif ✦',
                  style: TextStyle(color: muted, fontSize: 12))),
        ],
      );

  Widget _toggleRow(IconData i, String label, bool v, ValueChanged<bool> f) =>
      Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: glass(),
        child: Row(children: [
          Icon(i, color: muted, size: 20),
          const SizedBox(width: 12),
          Expanded(
              child: Text(label,
                  style: const TextStyle(fontWeight: FontWeight.w600))),
          Switch(value: v, activeThumbColor: cyan, onChanged: f),
        ]),
      );

  void _privacyDialog() => showDialog(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: card,
          title: const Text('Privacy Policy'),
          content: const Text(
              'VeloVPN কোনো account চায় না। Server config ফোনে encrypted থাকে। '
              'VPN চালু থাকলে traffic তোমার বেছে নেওয়া server দিয়ে যায় — '
              'server-এর মালিকই তার log নীতির জন্য দায়ী। App নিজে browsing history রাখে না।'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('ঠিক আছে'))
          ],
        ),
      );
}

class _Backdrop extends StatelessWidget {
  const _Backdrop();
  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -.35), radius: 1.25,
            colors: [Color(0xFF12202F), bg],
          ),
        ),
      );
}

class _Spark extends CustomPainter {
  final Color color;
  final double v;
  _Spark(this.color, this.v);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final path = Path();
    final amp = (v.clamp(0, 200) / 200) * size.height * .8 + 2;
    for (var i = 0; i <= 24; i++) {
      final x = size.width * i / 24;
      final y = size.height - (math.sin(i * 1.3) * .5 + .5) * amp;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(_Spark old) => old.v != v;
}
