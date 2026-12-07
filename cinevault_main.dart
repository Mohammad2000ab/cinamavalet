import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:url_launcher/url_launcher.dart';

late Database db;
String apiKey = '';
String userName = 'محمد';
final tick = ValueNotifier<int>(0);
const bg = Color(0xFF0B0A14);
const surf = Color(0xFF16132B);
const surf2 = Color(0xFF211C3F);
const pri = Color(0xFF7C4DFF);
const grn = Color(0xFF4ADE80);
const gold = Color(0xFFFFC83D);
const imgBase = 'https://image.tmdb.org/t/p/';
typedef Rec = Map<String, Object?>;
const months = ['ژانویه', 'فوریه', 'مارس', 'آوریل', 'مه', 'ژوئن', 'ژوئیه', 'اوت', 'سپتامبر', 'اکتبر', 'نوامبر', 'دسامبر'];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  db = await openDatabase(
    p.join(await getDatabasesPath(), 'cinevault.db'),
    version: 1,
    onCreate: (d, v) async {
      await d.execute('CREATE TABLE kv(k TEXT PRIMARY KEY, v TEXT)');
      await d.execute(
          "CREATE TABLE shows(id INTEGER PRIMARY KEY, name TEXT, poster TEXT, backdrop TEXT, overview TEXT, status TEXT, added INTEGER, fav INTEGER DEFAULT 0, state TEXT DEFAULT 'watching')");
      await d.execute(
          'CREATE TABLE eps(show INTEGER, season INTEGER, ep INTEGER, name TEXT, air TEXT, runtime INTEGER, watched INTEGER DEFAULT 0, wat INTEGER, PRIMARY KEY(show, season, ep))');
      await d.execute(
          'CREATE TABLE movies(id INTEGER PRIMARY KEY, title TEXT, poster TEXT, backdrop TEXT, rel TEXT, runtime INTEGER, added INTEGER, watched INTEGER DEFAULT 0, watchlist INTEGER DEFAULT 0, fav INTEGER DEFAULT 0, wat INTEGER)');
    },
  );
  apiKey = await kvGet('key') ?? '';
  userName = await kvGet('name') ?? 'محمد';
  runApp(const App());
}

// ---------- helpers ----------
Future<String?> kvGet(String k) async {
  final r = await db.query('kv', where: 'k=?', whereArgs: [k]);
  return r.isEmpty ? null : r.first['v'] as String?;
}

Future<void> kvSet(String k, String v) async {
  await db.insert('kv', {'k': k, 'v': v}, conflictAlgorithm: ConflictAlgorithm.replace);
}

String fa(Object? s) => (s ?? '')
    .toString()
    .replaceAllMapped(RegExp(r'[0-9]'), (m) => '۰۱۲۳۴۵۶۷۸۹'[int.parse(m[0]!)]);
String titleOf(Map m) => (m['name'] ?? m['title'] ?? '').toString();
String ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
int nowMs() => DateTime.now().millisecondsSinceEpoch;

int? daysLeft(Object? air) {
  final dt = DateTime.tryParse('${air ?? ''}');
  if (dt == null) return null;
  final t = DateTime.now();
  return (dt.difference(DateTime(t.year, t.month, t.day)).inHours / 24).round();
}

String leftText(int d) => d <= 0 ? 'امروز' : (d == 1 ? 'فردا' : 'تا ${fa(d)} روز دیگر');
String epLabel(Rec r) => 'فصل ${fa(r['season'])} • قسمت ${fa(r['ep'])}';

Future<Map<String, dynamic>> tmdb(String path, [Map<String, String> q = const {}]) async {
  final params = <String, String>{'language': 'fa-IR', ...q};
  final bearer = apiKey.length > 40;
  if (!bearer) params['api_key'] = apiKey;
  final uri = Uri.https('api.themoviedb.org', '/3$path', params);
  final r = await http
      .get(uri, headers: bearer ? {'Authorization': 'Bearer $apiKey'} : <String, String>{})
      .timeout(const Duration(seconds: 25));
  if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
  return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
}

Future<List> list(String path, [Map<String, String> q = const {}]) async => (await tmdb(path, q))['results'] as List;

Widget poster(String? path, {double w = 90, double h = 135, String size = 'w342', double r = 10}) => ClipRRect(
      borderRadius: BorderRadius.circular(r),
      child: (path == null || path.isEmpty)
          ? Container(width: w, height: h, color: surf2, child: const Icon(Icons.movie_outlined, color: Colors.white24))
          : Image.network('$imgBase$size$path',
              width: w, height: h, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: w, height: h, color: surf2)),
    );

BoxDecoration box([Color c = surf]) => BoxDecoration(color: c, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0x14FFFFFF)));

void openItem(BuildContext c, Map m, String def) {
  final t = (m['media_type'] ?? def).toString();
  if (t == 'person') return;
  final id = m['id'] as int;
  Navigator.push(c, MaterialPageRoute(builder: (_) => t == 'movie' ? MovieDetail(id) : ShowDetail(id)));
}

void trailer(BuildContext c, Map d) {
  final vs = ((d['videos'] as Map?)?['results'] as List?) ?? [];
  final yt = vs.where((x) => x['site'] == 'YouTube').toList();
  dynamic pick;
  for (final x in yt) {
    if (x['type'] == 'Trailer') {
      pick = x;
      break;
    }
  }
  pick ??= yt.isEmpty ? null : yt.first;
  if (pick == null) {
    ScaffoldMessenger.of(c).showSnackBar(const SnackBar(content: Text('تریلری پیدا نشد')));
    return;
  }
  launchUrl(Uri.parse('https://www.youtube.com/watch?v=${pick['key']}'), mode: LaunchMode.externalApplication);
}

Future<void> addShow(int id, Map d, String state) async {
  await db.insert(
      'shows',
      {
        'id': id,
        'name': d['name'],
        'poster': d['poster_path'],
        'backdrop': d['backdrop_path'],
        'overview': d['overview'],
        'status': d['status'],
        'added': nowMs(),
        'fav': 0,
        'state': state,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore);
  await syncEps(id, d);
}

Future<void> syncEps(int id, Map d) async {
  for (final s in (d['seasons'] as List? ?? [])) {
    final n = s['season_number'] as int;
    if (n == 0) continue;
    final sd = await tmdb('/tv/$id/season/$n');
    final b = db.batch();
    for (final e in (sd['episodes'] as List)) {
      b.insert('eps', {'show': id, 'season': n, 'ep': e['episode_number'], 'name': e['name'], 'air': e['air_date'], 'runtime': e['runtime'], 'watched': 0},
          conflictAlgorithm: ConflictAlgorithm.ignore);
      b.update('eps', {'name': e['name'], 'air': e['air_date'], 'runtime': e['runtime']},
          where: 'show=? AND season=? AND ep=?', whereArgs: [id, n, e['episode_number']]);
    }
    await b.commit(noResult: true);
  }
}

Future<void> setEp(int show, int s, int e, bool w) async {
  await db.update('eps', <String, Object?>{'watched': w ? 1 : 0, 'wat': w ? nowMs() : null},
      where: 'show=? AND season=? AND ep=?', whereArgs: [show, s, e]);
  if (w) await db.update('shows', {'state': 'watching'}, where: 'id=?', whereArgs: [show]);
  tick.value++;
}

Future<void> setMovie(Map d, String field, int val) async {
  final id = d['id'] as int;
  await db.insert(
      'movies',
      {
        'id': id,
        'title': d['title'],
        'poster': d['poster_path'],
        'backdrop': d['backdrop_path'],
        'rel': d['release_date'],
        'runtime': d['runtime'],
        'added': nowMs(),
        'watched': 0,
        'watchlist': 0,
        'fav': 0,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore);
  final up = <String, Object?>{field: val};
  if (field == 'watched') up['wat'] = val == 1 ? nowMs() : null;
  await db.update('movies', up, where: 'id=?', whereArgs: [id]);
  tick.value++;
}

const nextSql = '''
SELECT s.id, s.name, s.poster, e.season, e.ep, e.name AS en, e.air,
 (SELECT COUNT(*) FROM eps x WHERE x.show=s.id AND x.watched=1) AS w,
 (SELECT COUNT(*) FROM eps x WHERE x.show=s.id AND x.air>'' AND x.air<=date('now')) AS tot
FROM shows s JOIN eps e ON e.show=s.id AND e.watched=0 AND e.air>'' AND e.air<=date('now')
WHERE s.state='watching' AND e.season*1000+e.ep = (SELECT MIN(y.season*1000+y.ep) FROM eps y WHERE y.show=s.id AND y.watched=0 AND y.air>'' AND y.air<=date('now'))
ORDER BY s.added DESC''';

const soonSql = '''
SELECT s.id, s.name, s.poster, e.season, e.ep, e.name AS en, e.air
FROM shows s JOIN eps e ON e.show=s.id AND e.watched=0 AND e.air>date('now')
WHERE e.season*1000+e.ep = (SELECT MIN(y.season*1000+y.ep) FROM eps y WHERE y.show=s.id AND y.watched=0 AND y.air>date('now'))
ORDER BY e.air''';

const allSql = '''
SELECT s.id, s.name, s.poster, s.status, s.state,
 (SELECT COUNT(*) FROM eps x WHERE x.show=s.id AND x.watched=1) AS w,
 (SELECT COUNT(*) FROM eps x WHERE x.show=s.id AND x.air>'' AND x.air<=date('now')) AS tot,
 (SELECT COUNT(DISTINCT season) FROM eps x WHERE x.show=s.id) AS ns,
 (SELECT COUNT(*) FROM eps x WHERE x.show=s.id) AS ne
FROM shows s ORDER BY s.added DESC''';

String kind(Rec r) {
  final w = r['w'] as int, tot = r['tot'] as int;
  final ended = r['status'] == 'Ended' || r['status'] == 'Canceled';
  if (r['state'] == 'plan' && w == 0) return 'plan';
  if (tot > 0 && w >= tot && ended) return 'done';
  return 'watching';
}

Widget head(String t, {VoidCallback? onAll}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 8, 8),
      child: Row(children: [
        Container(width: 4, height: 18, decoration: BoxDecoration(color: pri, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 8),
        Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const Spacer(),
        if (onAll != null) TextButton(onPressed: onAll, child: const Text('مشاهده همه', style: TextStyle(color: pri))),
      ]),
    );

// ---------- app ----------
class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'سینه‌ولت',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          fontFamily: 'Vazir',
          colorScheme: const ColorScheme.dark(primary: pri, surface: surf),
          scaffoldBackgroundColor: bg,
          appBarTheme: const AppBarTheme(backgroundColor: bg, elevation: 0, scrolledUnderElevation: 0),
          navigationBarTheme: const NavigationBarThemeData(backgroundColor: surf, indicatorColor: Color(0x447C4DFF)),
        ),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Root(),
      );
}

class Root extends StatefulWidget {
  const Root({super.key});
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  @override
  Widget build(BuildContext context) => apiKey.isEmpty ? Setup(onDone: () => setState(() {})) : const Shell();
}

class Setup extends StatefulWidget {
  final VoidCallback onDone;
  const Setup({super.key, required this.onDone});
  @override
  State<Setup> createState() => _SetupState();
}

class _SetupState extends State<Setup> {
  final c = TextEditingController();
  String err = '';
  bool busy = false;

  Future<void> save() async {
    final k = c.text.trim();
    if (k.isEmpty) return;
    setState(() {
      busy = true;
      err = '';
    });
    apiKey = k;
    try {
      await tmdb('/configuration');
      await kvSet('key', k);
      widget.onDone();
    } catch (_) {
      apiKey = '';
      if (mounted) setState(() => err = 'کلید درست نیست یا اینترنت وصل نیست');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(24), children: [
            const SizedBox(height: 30),
            Center(child: Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: pri, borderRadius: BorderRadius.circular(24)), child: const Icon(Icons.play_arrow_rounded, size: 56, color: Colors.white))),
            const SizedBox(height: 14),
            const Center(child: Text('سینه‌ولت', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800))),
            const Center(child: Text('دنبال کن، کشف کن، هیچ قسمتی را از دست نده', style: TextStyle(color: Colors.white60))),
            const SizedBox(height: 26),
            const Text(
                'برای دریافت اطلاعات فیلم و سریال به یک کلید رایگان TMDB نیاز داریم:\n\n'
                '۱) در سایت themoviedb.org ثبت‌نام کن\n'
                '۲) از Settings وارد بخش API شو و کلید بگیر (نوع Developer)\n'
                '۳) مقدار «API Key» یا «API Read Access Token» را اینجا بچسبان',
                style: TextStyle(height: 1.9, color: Colors.white70)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => launchUrl(Uri.parse('https://www.themoviedb.org/settings/api'), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new),
              label: const Text('باز کردن صفحهٔ کلید TMDB'),
            ),
            const SizedBox(height: 16),
            TextField(controller: c, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'کلید API', border: OutlineInputBorder())),
            if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err, style: const TextStyle(color: Colors.redAccent))),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: pri, foregroundColor: Colors.white, minimumSize: const Size(0, 52)),
              onPressed: busy ? null : save,
              child: busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('ذخیره و شروع', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
      );
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int i = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: IndexedStack(index: i, children: [HomePage(go: (x) => setState(() => i = x)), const ShowsPage(), const WatchlistPage(), const CalendarPage(), const MorePage()]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: i,
          onDestinationSelected: (x) => setState(() => i = x),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home, color: pri), label: 'خانه'),
            NavigationDestination(icon: Icon(Icons.tv_outlined), selectedIcon: Icon(Icons.tv, color: pri), label: 'سریال‌های من'),
            NavigationDestination(icon: Icon(Icons.bookmark_border), selectedIcon: Icon(Icons.bookmark, color: pri), label: 'لیست تماشا'),
            NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month, color: pri), label: 'تقویم'),
            NavigationDestination(icon: Icon(Icons.more_horiz), selectedIcon: Icon(Icons.more_horiz, color: pri), label: 'بیشتر'),
          ],
        ),
      );
}

// ---------- home ----------
class HomePage extends StatefulWidget {
  final void Function(int) go;
  const HomePage({super.key, required this.go});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Rec> all = [], next = [], soon = [];
  int mins = 0;

  @override
  void initState() {
    super.initState();
    tick.addListener(load);
    load();
  }

  @override
  void dispose() {
    tick.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    final a = await db.rawQuery(allSql);
    final n = await db.rawQuery(nextSql);
    final s = await db.rawQuery(soonSql);
    final m1 = Sqflite.firstIntValue(await db.rawQuery('SELECT COALESCE(SUM(COALESCE(runtime,40)),0) FROM eps WHERE watched=1')) ?? 0;
    final m2 = Sqflite.firstIntValue(await db.rawQuery('SELECT COALESCE(SUM(COALESCE(runtime,100)),0) FROM movies WHERE watched=1')) ?? 0;
    if (mounted) {
      setState(() {
        all = a;
        next = n;
        soon = s;
        mins = m1 + m2;
      });
    }
  }

  Widget stat(IconData i, Color c, String l, String v) => Container(
        width: 150,
        margin: const EdgeInsetsDirectional.only(end: 10),
        padding: const EdgeInsets.all(14),
        decoration: box(),
        child: Row(children: [
          Icon(i, color: c, size: 30),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(l, style: const TextStyle(color: Colors.white60, fontSize: 11), maxLines: 1),
            Text(v, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          ])),
        ]),
      );

  Widget contCard(Rec r) {
    final w = r['w'] as int, tot = r['tot'] as int;
    return GestureDetector(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ShowDetail(r['id'] as int))),
      child: Container(
        width: 140,
        margin: const EdgeInsetsDirectional.only(end: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Stack(children: [
            poster(r['poster'] as String?, w: 140, h: 200),
            Positioned(bottom: 0, left: 0, right: 0, child: LinearProgressIndicator(value: tot == 0 ? 0 : w / tot, color: pri, backgroundColor: Colors.black54, minHeight: 4)),
            Positioned(
              top: 8,
              right: 8,
              child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)), child: Text('ف${fa(r['season'])} ق${fa(r['ep'])}', style: const TextStyle(fontSize: 11))),
            ),
            Positioned(
              bottom: 12,
              left: 8,
              child: InkWell(onTap: () => setEp(r['id'] as int, r['season'] as int, r['ep'] as int, true), child: const CircleAvatar(radius: 17, backgroundColor: pri, child: Icon(Icons.check, size: 20, color: Colors.white))),
            ),
          ]),
          const SizedBox(height: 6),
          Text('${r['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          Text('${fa(tot == 0 ? 0 : (w * 100 / tot).round())}٪ پیشرفت', style: const TextStyle(color: Colors.white54, fontSize: 11)),
        ]),
      ),
    );
  }

  Widget soonRow(Rec r) {
    final d = daysLeft(r['air']);
    return InkWell(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ShowDetail(r['id'] as int))),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        padding: const EdgeInsets.all(10),
        decoration: box(),
        child: Row(children: [
          poster(r['poster'] as String?, w: 50, h: 72, r: 8),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(epLabel(r), style: const TextStyle(color: Colors.white60, fontSize: 12)),
            if (d != null) Text(leftText(d), style: const TextStyle(color: grn, fontSize: 12, fontWeight: FontWeight.w700)),
          ])),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final watching = all.where((r) => kind(r) == 'watching').length;
    final plan = all.where((r) => kind(r) == 'plan').length;
    final done = all.where((r) => kind(r) == 'done').length;
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      Container(
        padding: const EdgeInsets.fromLTRB(20, 56, 12, 24),
        decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: [Color(0xFF3A1F8F), bg])),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(3), decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [pri, Color(0xFFE040FB)])), child: CircleAvatar(radius: 30, backgroundColor: surf, child: Text(userName.isEmpty ? '؟' : userName[0], style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)))),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('خوش آمدی', style: TextStyle(color: Colors.white70)),
            Text('$userName 👋', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
            const Text('دنبال کن، کشف کن، هیچ قسمتی را از دست نده', style: TextStyle(color: Colors.white60, fontSize: 12)),
          ])),
          IconButton(icon: const Icon(Icons.search, size: 28), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchPage()))),
        ]),
      ),
      SizedBox(
        height: 78,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
          stat(Icons.tv, const Color(0xFF40C4FF), 'در حال تماشا', fa(watching)),
          stat(Icons.bookmark, const Color(0xFF40C4FF), 'در لیست تماشا', fa(plan)),
          stat(Icons.check_circle, grn, 'تکمیل‌شده', fa(done)),
          stat(Icons.schedule, pri, 'کل زمان تماشا', '${fa(mins ~/ 60)} ساعت'),
        ]),
      ),
      if (all.isEmpty)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Column(children: [
            const Icon(Icons.movie_filter_outlined, size: 60, color: Colors.white24),
            const SizedBox(height: 12),
            const Text('هنوز سریالی اضافه نکرده‌ای', style: TextStyle(color: Colors.white60)),
            const SizedBox(height: 14),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: pri), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DiscoverPage())), child: const Text('شروع کشف')),
          ]),
        ),
      if (next.isNotEmpty) ...[
        head('ادامهٔ تماشا', onAll: () => widget.go(1)),
        SizedBox(height: 275, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [for (final r in next) contCard(r)])),
      ],
      if (soon.isNotEmpty) ...[
        head('قسمت‌های پیش‌رو', onAll: () => widget.go(3)),
        for (final r in soon.take(4)) soonRow(r),
      ],
    ]);
  }
}

// ---------- my shows ----------
class ShowsPage extends StatefulWidget {
  const ShowsPage({super.key});
  @override
  State<ShowsPage> createState() => _ShowsPageState();
}

class _ShowsPageState extends State<ShowsPage> {
  List<Rec> all = [];
  String f = 'all';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    tick.addListener(load);
    load();
  }

  @override
  void dispose() {
    tick.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    final a = await db.rawQuery(allSql);
    if (mounted) setState(() => all = a);
  }

  Future<void> refresh() async {
    setState(() => busy = true);
    try {
      final ids = await db.query('shows', columns: ['id'], where: "status IS NOT 'Ended' AND status IS NOT 'Canceled'");
      for (final r in ids) {
        final id = r['id'] as int;
        await syncEps(id, await tmdb('/tv/$id'));
      }
    } catch (_) {}
    if (mounted) setState(() => busy = false);
    tick.value++;
  }

  @override
  Widget build(BuildContext context) {
    int cnt(String k) => all.where((r) => kind(r) == k).length;
    final shown = all.where((r) => f == 'all' || kind(r) == f).toList();
    final chips = {'all': 'همه (${fa(all.length)})', 'watching': 'در حال تماشا (${fa(cnt('watching'))})', 'plan': 'برنامه برای تماشا (${fa(cnt('plan'))})', 'done': 'تکمیل‌شده (${fa(cnt('done'))})'};
    return Scaffold(
      appBar: AppBar(
        title: const Text('سریال‌های من', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          busy
              ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
              : IconButton(icon: const Icon(Icons.refresh), tooltip: 'به‌روزرسانی قسمت‌ها', onPressed: refresh),
          IconButton(icon: const Icon(Icons.search), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchPage()))),
        ],
      ),
      body: Column(children: [
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final e in chips.entries)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: ChoiceChip(label: Text(e.value), selected: f == e.key, selectedColor: pri, labelStyle: TextStyle(color: f == e.key ? Colors.white : Colors.white70), onSelected: (_) => setState(() => f = e.key)),
              ),
          ]),
        ),
        Expanded(
          child: shown.isEmpty
              ? const Center(child: Text('اینجا هنوز چیزی نیست', style: TextStyle(color: Colors.white54)))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final r = shown[i];
                    final w = r['w'] as int, tot = r['tot'] as int;
                    final pct = tot == 0 ? 0 : (w * 100 / tot).round();
                    return InkWell(
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ShowDetail(r['id'] as int))),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: box(),
                        child: Row(children: [
                          poster(r['poster'] as String?, w: 62, h: 90, r: 8),
                          const SizedBox(width: 12),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${r['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                            const SizedBox(height: 2),
                            Text('${fa(r['ns'])} فصل • ${fa(r['ne'])} قسمت', style: const TextStyle(color: Colors.white54, fontSize: 12)),
                            const SizedBox(height: 10),
                            Row(children: [
                              Expanded(child: LinearProgressIndicator(value: tot == 0 ? 0 : (w / tot).clamp(0, 1).toDouble(), color: pri, backgroundColor: Colors.white12, minHeight: 5, borderRadius: BorderRadius.circular(4))),
                              const SizedBox(width: 8),
                              Text('${fa(pct)}٪', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                            ]),
                          ])),
                          const SizedBox(width: 8),
                          Container(width: 40, height: 40, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white38)), child: const Icon(Icons.play_arrow)),
                        ]),
                      ),
                    );
                  }),
        ),
      ]),
    );
  }
}

// ---------- watchlist ----------
class WatchlistPage extends StatefulWidget {
  const WatchlistPage({super.key});
  @override
  State<WatchlistPage> createState() => _WatchlistPageState();
}

class _WatchlistPageState extends State<WatchlistPage> {
  List<Rec> shows = [], movies = [];

  @override
  void initState() {
    super.initState();
    tick.addListener(load);
    load();
  }

  @override
  void dispose() {
    tick.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    final a = (await db.rawQuery(allSql)).where((r) => kind(r) == 'plan').toList();
    final m = await db.query('movies', where: 'watchlist=1', orderBy: 'added DESC');
    if (mounted) {
      setState(() {
        shows = a;
        movies = m;
      });
    }
  }

  Widget grid(List<Rec> l, bool isShow) => GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: .54, crossAxisSpacing: 10, mainAxisSpacing: 10),
        itemCount: l.length,
        itemBuilder: (_, i) => GestureDetector(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => isShow ? ShowDetail(l[i]['id'] as int) : MovieDetail(l[i]['id'] as int))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: poster(l[i]['poster'] as String?, w: double.infinity, h: double.infinity)),
            const SizedBox(height: 4),
            Text('${l[i][isShow ? 'name' : 'title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('لیست تماشا', style: TextStyle(fontWeight: FontWeight.w800))),
        body: shows.isEmpty && movies.isEmpty
            ? const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('لیست تماشا خالی است.\nاز بخش کشف، فیلم یا سریال به آن اضافه کن.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white54, height: 1.8))))
            : ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                if (shows.isNotEmpty) ...[head('سریال‌ها'), grid(shows, true)],
                if (movies.isNotEmpty) ...[head('فیلم‌ها'), grid(movies, false)],
              ]),
      );
}

// ---------- calendar ----------
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});
  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  late DateTime month = DateTime(DateTime.now().year, DateTime.now().month, 1);
  late DateTime sel = DateTime.now();
  final ev = <String, List<Rec>>{};

  @override
  void initState() {
    super.initState();
    tick.addListener(load);
    load();
  }

  @override
  void dispose() {
    tick.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    final first = ymd(DateTime(month.year, month.month, 1));
    final last = ymd(DateTime(month.year, month.month + 1, 0));
    final r = await db.rawQuery(
        'SELECT s.id, s.name, s.poster, e.season, e.ep, e.name AS en, e.air FROM eps e JOIN shows s ON s.id=e.show WHERE e.air BETWEEN ? AND ? ORDER BY e.air',
        [first, last]);
    ev.clear();
    for (final x in r) {
      ev.putIfAbsent('${x['air']}', () => []).add(x);
    }
    if (mounted) setState(() {});
  }

  void move(int d) {
    month = DateTime(month.year, month.month + d, 1);
    sel = month;
    load();
  }

  @override
  Widget build(BuildContext context) {
    final offset = (DateTime(month.year, month.month, 1).weekday + 1) % 7;
    final dim = DateTime(month.year, month.month + 1, 0).day;
    final today = DateTime.now();
    final list = ev[ymd(sel)] ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('تقویم', style: TextStyle(fontWeight: FontWeight.w800))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: box(),
          child: Column(children: [
            Row(children: [
              TextButton(onPressed: () => move(-1), child: const Text('ماه قبل')),
              Expanded(child: Center(child: Text('${months[month.month - 1]} ${fa(month.year)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
              TextButton(onPressed: () => move(1), child: const Text('ماه بعد')),
            ]),
            Row(children: [for (final w in ['ش', 'ی', 'د', 'س', 'چ', 'پ', 'ج']) Expanded(child: Center(child: Text(w, style: const TextStyle(color: Colors.white54))))]),
            const SizedBox(height: 6),
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (var i = 0; i < offset; i++) const SizedBox(),
                for (var d = 1; d <= dim; d++)
                  GestureDetector(
                    onTap: () => setState(() => sel = DateTime(month.year, month.month, d)),
                    child: Container(
                      margin: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: (sel.year == month.year && sel.month == month.month && sel.day == d) ? pri : null,
                        border: (today.year == month.year && today.month == month.month && today.day == d) ? Border.all(color: pri) : null,
                      ),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(fa(d)),
                        if (ev.containsKey(ymd(DateTime(month.year, month.month, d)))) Container(width: 5, height: 5, margin: const EdgeInsets.only(top: 2), decoration: const BoxDecoration(shape: BoxShape.circle, color: grn)),
                      ]),
                    ),
                  ),
              ],
            ),
          ]),
        ),
        head('${fa(sel.day)} ${months[sel.month - 1]}'),
        if (list.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Center(child: Text('قسمتی در این روز پخش نمی‌شود', style: TextStyle(color: Colors.white54)))),
        for (final r in list)
          InkWell(
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ShowDetail(r['id'] as int))),
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: surf, borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                Container(width: 4, height: 64, margin: const EdgeInsetsDirectional.only(end: 10), decoration: BoxDecoration(color: pri, borderRadius: BorderRadius.circular(2))),
                poster(r['poster'] as String?, w: 44, h: 64, r: 8),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(epLabel(r), style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  if (daysLeft(r['air']) != null) Text(daysLeft(r['air'])! < 0 ? 'پخش شده' : leftText(daysLeft(r['air'])!), style: const TextStyle(color: grn, fontSize: 12)),
                ])),
              ]),
            ),
          ),
      ]),
    );
  }
}

// ---------- more ----------
class MorePage extends StatelessWidget {
  const MorePage({super.key});
  @override
  Widget build(BuildContext context) {
    Widget tile(IconData i, String t, Widget page) => Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: box(),
          child: ListTile(
            leading: Icon(i, color: pri),
            title: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
            trailing: const Icon(Icons.chevron_left, color: Colors.white38),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('بیشتر', style: TextStyle(fontWeight: FontWeight.w800))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        tile(Icons.explore_outlined, 'کشف', const DiscoverPage()),
        tile(Icons.bar_chart, 'آمار', const StatsPage()),
        tile(Icons.settings_outlined, 'تنظیمات', const SettingsPage()),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), gradient: const LinearGradient(colors: [Color(0xFF3A1F8F), Color(0xFF1B1240)])),
          child: Row(children: [
            const Icon(Icons.workspace_premium, color: gold, size: 40),
            const SizedBox(width: 12),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('ارتقا به پرمیوم', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              Text('همهٔ امکانات را باز کن', style: TextStyle(color: Colors.white70, fontSize: 12)),
            ])),
            Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), decoration: BoxDecoration(color: gold, borderRadius: BorderRadius.circular(10)), child: const Text('به‌زودی', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 12))),
          ]),
        ),
      ]),
    );
  }
}

// ---------- discover & search ----------
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key});
  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  String type = 'tv', cat = 'popular';
  late Future<List> fut = fetch();

  Future<List> fetch() {
    final paths = {
      'tv': {'popular': '/tv/popular', 'trending': '/trending/tv/week', 'top': '/tv/top_rated', 'new': '/tv/on_the_air'},
      'movie': {'popular': '/movie/popular', 'trending': '/trending/movie/week', 'top': '/movie/top_rated', 'new': '/movie/now_playing'},
    };
    return list(paths[type]![cat]!);
  }

  void upd(void Function() fn) {
    setState(() {
      fn();
      fut = fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    const cats = {'popular': 'محبوب', 'trending': 'پرطرفدار', 'top': 'برترین‌ها', 'new': 'تازه‌ها'};
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)),
        title: const Text('کشف', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [IconButton(icon: const Icon(Icons.search), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchPage())))],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'tv', label: Text('سریال')), ButtonSegment(value: 'movie', label: Text('فیلم'))],
            selected: {type},
            onSelectionChanged: (s) => upd(() => type = s.first),
          ),
        ),
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final e in cats.entries)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: ChoiceChip(label: Text(e.value), selected: cat == e.key, selectedColor: pri, labelStyle: TextStyle(color: cat == e.key ? Colors.white : Colors.white70), onSelected: (_) => upd(() => cat = e.key)),
              ),
          ]),
        ),
        Expanded(
          child: FutureBuilder<List>(
            future: fut,
            builder: (_, s) {
              if (s.hasError) return const Center(child: Text('اینترنت یا کلید API را بررسی کن', style: TextStyle(color: Colors.white54)));
              if (!s.hasData) return const Center(child: CircularProgressIndicator());
              final l = s.data!;
              return GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: .54, crossAxisSpacing: 10, mainAxisSpacing: 10),
                itemCount: l.length,
                itemBuilder: (_, i) {
                  final m = l[i] as Map;
                  return GestureDetector(
                    onTap: () => openItem(context, m, type),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: poster(m['poster_path'] as String?, w: double.infinity, h: double.infinity)),
                      const SizedBox(height: 4),
                      Text(titleOf(m), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                    ]),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  List res = [];
  bool loading = false, done = false;
  String err = '';

  Future<void> search(String q) async {
    q = q.trim();
    if (q.isEmpty) return;
    setState(() {
      loading = true;
      err = '';
    });
    try {
      final r = await list('/search/multi', {'query': q});
      res = r.where((m) => m['media_type'] != 'person').toList();
      done = true;
    } catch (_) {
      err = 'جستجو انجام نشد. اینترنت را بررسی کن';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)),
          title: TextField(
            autofocus: true,
            onSubmitted: search,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(hintText: 'جستجوی فیلم و سریال...', filled: true, fillColor: surf, isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none)),
          ),
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : (err.isNotEmpty || (done && res.isEmpty))
                ? Center(child: Text(err.isEmpty ? 'نتیجه‌ای پیدا نشد' : err, style: const TextStyle(color: Colors.white54)))
                : ListView.builder(
                    itemCount: res.length,
                    itemBuilder: (_, i) {
                      final m = res[i] as Map;
                      final yr = '${m['first_air_date'] ?? m['release_date'] ?? ''}';
                      return ListTile(
                        onTap: () => openItem(context, m, 'tv'),
                        leading: poster(m['poster_path'] as String?, w: 46, h: 69, size: 'w185', r: 6),
                        title: Text(titleOf(m)),
                        subtitle: Text('${m['media_type'] == 'movie' ? 'فیلم' : 'سریال'}${yr.length >= 4 ? ' • ${fa(yr.substring(0, 4))}' : ''}'),
                      );
                    }),
      );
}

// ---------- stats ----------
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});
  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  int range = 1;
  static const labels = ['۱ ماه', '۳ ماه', '۶ ماه', '۱ سال', 'همه'];
  static const days = [30, 90, 180, 365, 0];
  int shows = 0, mins = 0, epsN = 0;
  List<int> bars = List.filled(24, 0);
  String from = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final now = nowMs();
    final since = days[range] == 0 ? 0 : now - days[range] * 86400000;
    final e = await db.rawQuery('SELECT show, runtime, wat FROM eps WHERE watched=1 AND wat IS NOT NULL AND wat>=?', [since]);
    final m = await db.rawQuery('SELECT runtime FROM movies WHERE watched=1 AND wat IS NOT NULL AND wat>=?', [since]);
    var minWat = now;
    for (final r in e) {
      final w = r['wat'] as int;
      if (w < minWat) minWat = w;
    }
    final start = days[range] == 0 ? minWat : since;
    final span = (now - start).clamp(1, 1 << 50);
    final b = List.filled(24, 0);
    for (final r in e) {
      var k = (((r['wat'] as int) - start) * 24 ~/ span);
      if (k > 23) k = 23;
      if (k < 0) k = 0;
      b[k]++;
    }
    var t = 0;
    for (final r in e) {
      t += (r['runtime'] as int?) ?? 40;
    }
    for (final r in m) {
      t += (r['runtime'] as int?) ?? 100;
    }
    final dt = DateTime.fromMillisecondsSinceEpoch(start);
    if (mounted) {
      setState(() {
        shows = e.map((r) => r['show']).toSet().length;
        mins = t;
        epsN = e.length;
        bars = b;
        from = '${fa(dt.day)} ${months[dt.month - 1]}';
      });
    }
  }

  Widget sb(String l, String v) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: box(),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l, style: const TextStyle(color: Colors.white60, fontSize: 11)),
            const SizedBox(height: 4),
            Text(v, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final mx = bars.reduce((a, b) => a > b ? a : b);
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)),
        title: const Text('آمار', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SizedBox(
          height: 42,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (var i = 0; i < labels.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(label: Text(labels[i]), selected: range == i, selectedColor: pri, labelStyle: TextStyle(color: range == i ? Colors.white : Colors.white70), onSelected: (_) {
                  range = i;
                  load();
                }),
              ),
          ]),
        ),
        const SizedBox(height: 14),
        Row(children: [sb('سریال‌های دیده‌شده', fa(shows)), const SizedBox(width: 10), sb('کل زمان تماشا', '${fa(mins ~/ 60)} ساعت'), const SizedBox(width: 10), sb('قسمت‌های دیده‌شده', fa(epsN))]),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
          decoration: box(),
          child: Column(children: [
            SizedBox(
              height: 140,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (final v in bars)
                  Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 1.5), child: Align(alignment: Alignment.bottomCenter, child: Container(height: mx == 0 ? 3 : (v == 0 ? 3 : 8 + 120 * v / mx), decoration: BoxDecoration(color: v == 0 ? Colors.white12 : pri, borderRadius: BorderRadius.circular(3)))))),
              ]),
            ),
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(from, style: const TextStyle(color: Colors.white54, fontSize: 11)),
              Text('${fa(now.day)} ${months[now.month - 1]}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
            ]),
          ]),
        ),
        const SizedBox(height: 10),
        const Text('نمودار تعداد قسمت‌های دیده‌شده در بازهٔ انتخابی', textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 11)),
      ]),
    );
  }
}

// ---------- settings ----------
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  Future<String?> ask(BuildContext c, String title, String init, {bool ltr = false}) {
    final t = TextEditingController(text: init);
    return showDialog<String>(
      context: c,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: t, textDirection: ltr ? TextDirection.ltr : null),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('لغو')),
          TextButton(onPressed: () => Navigator.pop(ctx, t.text.trim()), child: const Text('ذخیره')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget tile(IconData i, String t, String s, VoidCallback f) => ListTile(leading: Icon(i, color: pri), title: Text(t), subtitle: s.isEmpty ? null : Text(s), onTap: f);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)),
        title: const Text('تنظیمات', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Container(
          decoration: box(),
          child: Column(children: [
            tile(Icons.person_outline, 'حساب کاربری', userName, () async {
              final n = await ask(context, 'نام شما', userName);
              if (n != null && n.isNotEmpty) {
                userName = n;
                await kvSet('name', n);
                tick.value++;
              }
            }),
            const Divider(height: 1),
            tile(Icons.key, 'کلید TMDB', 'تغییر کلید API', () async {
              final k = await ask(context, 'کلید TMDB', apiKey, ltr: true);
              if (k != null && k.isNotEmpty) {
                apiKey = k;
                await kvSet('key', k);
              }
            }),
            const Divider(height: 1),
            tile(Icons.delete_outline, 'داده‌ها و حافظه', 'پاک کردن همهٔ سریال‌ها و فیلم‌های ذخیره‌شده', () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('همهٔ اطلاعات پاک شود؟'),
                  content: const Text('این کار قابل بازگشت نیست.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('خیر')),
                    TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('بله')),
                  ],
                ),
              );
              if (ok == true) {
                await db.delete('eps');
                await db.delete('shows');
                await db.delete('movies');
                tick.value++;
              }
            }),
            const Divider(height: 1),
            tile(Icons.info_outline, 'دربارهٔ سینه‌ولت', 'نسخه ۱٫۰٫۰', () {
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('سینه‌ولت'),
                  content: const Text('نسخه ۱٫۰٫۰\n\nسازنده: محمد عبدالهی\n\nاین برنامه از API سایت TMDB استفاده می‌کند ولی توسط TMDB تأیید یا پشتیبانی نشده است.'),
                  actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن'))],
                ),
              );
            }),
          ]),
        ),
      ]),
    );
  }
}

// ---------- show detail ----------
class ShowDetail extends StatefulWidget {
  final int id;
  const ShowDetail(this.id, {super.key});
  @override
  State<ShowDetail> createState() => _ShowDetailState();
}

class _ShowDetailState extends State<ShowDetail> {
  Map<String, dynamic>? d;
  String err = '';
  bool added = false, fav = false, busy = false;
  List<Rec> eps = [];

  @override
  void initState() {
    super.initState();
    tick.addListener(local);
    init();
  }

  @override
  void dispose() {
    tick.removeListener(local);
    super.dispose();
  }

  Future<void> init() async {
    try {
      final x = await tmdb('/tv/${widget.id}', {'append_to_response': 'videos', 'include_video_language': 'fa,en,null'});
      if ('${x['overview'] ?? ''}'.isEmpty) {
        try {
          final e = await tmdb('/tv/${widget.id}', {'language': 'en-US'});
          x['overview'] = e['overview'];
        } catch (_) {}
      }
      if (mounted) setState(() => d = x);
    } catch (_) {
      if (mounted) setState(() => err = 'دریافت اطلاعات ممکن نشد. اینترنت را بررسی کن');
    }
    await local();
  }

  Future<void> local() async {
    final s = await db.query('shows', where: 'id=?', whereArgs: [widget.id]);
    final e = await db.query('eps', where: 'show=?', whereArgs: [widget.id], orderBy: 'season, ep');
    if (mounted) {
      setState(() {
        added = s.isNotEmpty;
        fav = s.isNotEmpty && s.first['fav'] == 1;
        eps = e;
      });
    }
  }

  Future<void> add(String state) async {
    setState(() => busy = true);
    try {
      await addShow(widget.id, d!, state);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('افزودن انجام نشد. دوباره تلاش کن')));
    }
    if (mounted) setState(() => busy = false);
    tick.value++;
  }

  Future<void> removeIt() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('این سریال از لیست‌ها حذف شود؟'),
        content: const Text('پیشرفت قسمت‌های دیده‌شده هم پاک می‌شود.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('خیر')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('بله')),
        ],
      ),
    );
    if (ok == true) {
      await db.delete('eps', where: 'show=?', whereArgs: [widget.id]);
      await db.delete('shows', where: 'id=?', whereArgs: [widget.id]);
      tick.value++;
    }
  }

  Future<void> markSeason(int n, bool on) async {
    await db.update('eps', <String, Object?>{'watched': on ? 1 : 0, 'wat': on ? nowMs() : null},
        where: "show=? AND season=? AND air>'' AND air<=date('now')", whereArgs: [widget.id, n]);
    if (on) await db.update('shows', {'state': 'watching'}, where: 'id=?', whereArgs: [widget.id]);
    tick.value++;
  }

  bool aired(Rec e, String today) {
    final a = '${e['air'] ?? ''}';
    return a.isNotEmpty && a.compareTo(today) <= 0;
  }

  Widget seasonTile(int n, List<Rec> l, String today) {
    final w = l.where((e) => e['watched'] == 1).length;
    final airedN = l.where((e) => aired(e, today)).length;
    final all = w >= airedN && airedN > 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: box(),
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text('فصل ${fa(n)}', style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text('${fa(w)} از ${fa(l.length)} قسمت', style: const TextStyle(color: Colors.white54, fontSize: 12)),
        children: [
          ListTile(dense: true, leading: Icon(all ? Icons.remove_done : Icons.done_all, color: pri), title: Text(all ? 'برداشتن علامت همه' : 'علامت‌گذاری همه به‌عنوان دیده‌شده'), onTap: () => markSeason(n, !all)),
          for (final e in l)
            CheckboxListTile(
              activeColor: pri,
              checkColor: Colors.white,
              value: e['watched'] == 1,
              onChanged: aired(e, today) ? (x) => setEp(widget.id, n, e['ep'] as int, x ?? false) : null,
              title: Text('قسمت ${fa(e['ep'])}${(e['name'] ?? '').toString().isEmpty ? '' : ' — ${e['name']}'}', style: TextStyle(color: aired(e, today) ? Colors.white : Colors.white38)),
              subtitle: Text(('${e['air'] ?? ''}').isEmpty ? 'تاریخ نامشخص' : fa(e['air']), style: const TextStyle(fontSize: 12, color: Colors.white38)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final x = d;
    if (x == null) {
      return Scaffold(appBar: AppBar(leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context))), body: Center(child: err.isEmpty ? const CircularProgressIndicator() : Text(err, style: const TextStyle(color: Colors.white54))));
    }
    final today = ymd(DateTime.now());
    final seasons = <int, List<Rec>>{};
    for (final e in eps) {
      seasons.putIfAbsent(e['season'] as int, () => []).add(e);
    }
    final airedN = eps.where((e) => aired(e, today)).length;
    final seen = eps.where((e) => e['watched'] == 1).length;
    Rec? nextEp;
    for (final e in eps) {
      if (e['watched'] != 1 && aired(e, today)) {
        nextEp = e;
        break;
      }
    }
    final ne = nextEp;
    final genres = ((x['genres'] as List?) ?? []).map((g) => '${g['name']}').toList();
    final rate = x['vote_average'] as num?;
    final yr = '${x['first_air_date'] ?? ''}';
    final stat = {'Returning Series': 'در حال پخش', 'Ended': 'پایان‌یافته', 'Canceled': 'لغو شده', 'In Production': 'در حال تولید'}[x['status']] ?? '${x['status'] ?? ''}';
    final back = x['backdrop_path'] ?? x['poster_path'];
    return Scaffold(
      body: ListView(padding: EdgeInsets.zero, children: [
        Stack(children: [
          back == null ? Container(height: 260, color: surf) : Image.network('${imgBase}w780$back', height: 260, width: double.infinity, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(height: 260, color: surf)),
          Container(height: 260, decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x66000000), bg]))),
          SafeArea(child: Padding(padding: const EdgeInsets.all(6), child: IconButton(style: IconButton.styleFrom(backgroundColor: Colors.black54), icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)))),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${x['name']}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (yr.length >= 4) Text(fa(yr.substring(0, 4)), style: const TextStyle(color: Colors.white70)),
              Text(stat, style: const TextStyle(color: pri, fontWeight: FontWeight.w700)),
              Text('${fa(x['number_of_seasons'])} فصل', style: const TextStyle(color: Colors.white70)),
              if (rate != null && rate > 0) Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: gold, borderRadius: BorderRadius.circular(6)), child: Text('TMDB ${fa(rate.toStringAsFixed(1).replaceAll('.', '٫'))}', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w800, fontSize: 12))),
            ]),
            const SizedBox(height: 12),
            if ('${x['overview'] ?? ''}'.isNotEmpty) Text('${x['overview']}', style: const TextStyle(height: 1.9, color: Colors.white70)),
            if (genres.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(spacing: 8, runSpacing: 6, children: [for (final g in genres) Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: pri)), child: Text(g, style: const TextStyle(color: pri, fontSize: 12)))])),
            const SizedBox(height: 18),
            if (!added) ...[
              FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: pri, foregroundColor: Colors.white, minimumSize: const Size(double.infinity, 50)), onPressed: busy ? null : () => add('watching'), icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.play_arrow), label: const Text('شروع تماشا', style: TextStyle(fontWeight: FontWeight.w700))),
              const SizedBox(height: 10),
              FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: surf2, foregroundColor: Colors.white, minimumSize: const Size(double.infinity, 50)), onPressed: busy ? null : () => add('plan'), icon: const Icon(Icons.bookmark_border), label: const Text('افزودن به لیست تماشا')),
            ] else ...[
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: pri, foregroundColor: Colors.white, minimumSize: const Size(double.infinity, 50)),
                onPressed: ne == null ? null : () => setEp(widget.id, ne['season'] as int, ne['ep'] as int, true),
                icon: const Icon(Icons.play_arrow),
                label: Text(ne == null ? 'همهٔ قسمت‌های پخش‌شده دیده شد' : 'ادامه تماشا • ${epLabel(ne)}', style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: surf2, foregroundColor: Colors.white, minimumSize: const Size(0, 48)), onPressed: removeIt, icon: const Icon(Icons.bookmark_remove_outlined), label: const Text('حذف از لیست‌ها'))),
                const SizedBox(width: 8),
                IconButton.filledTonal(icon: const Icon(Icons.play_circle_outline), onPressed: () => trailer(context, x)),
                IconButton.filledTonal(
                  icon: Icon(fav ? Icons.favorite : Icons.favorite_border, color: fav ? Colors.redAccent : null),
                  onPressed: () async {
                    await db.update('shows', {'fav': fav ? 0 : 1}, where: 'id=?', whereArgs: [widget.id]);
                    tick.value++;
                  },
                ),
              ]),
              const SizedBox(height: 18),
              Row(children: [
                const Text('پیشرفت', style: TextStyle(fontWeight: FontWeight.w800)),
                const Spacer(),
                Text('${fa(seen)} از ${fa(airedN)} قسمت', style: const TextStyle(color: Colors.white54, fontSize: 12)),
              ]),
              const SizedBox(height: 6),
              LinearProgressIndicator(value: airedN == 0 ? 0 : (seen / airedN).clamp(0, 1).toDouble(), color: pri, backgroundColor: Colors.white12, minHeight: 6, borderRadius: BorderRadius.circular(4)),
              const SizedBox(height: 16),
              for (final en in seasons.entries) seasonTile(en.key, en.value, today),
            ],
            if (!added) Padding(padding: const EdgeInsets.only(top: 16), child: OutlinedButton.icon(onPressed: () => trailer(context, x), icon: const Icon(Icons.play_circle_outline), label: const Text('تماشای تریلر'), style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 46)))),
          ]),
        ),
      ]),
    );
  }
}

// ---------- movie detail ----------
class MovieDetail extends StatefulWidget {
  final int id;
  const MovieDetail(this.id, {super.key});
  @override
  State<MovieDetail> createState() => _MovieDetailState();
}

class _MovieDetailState extends State<MovieDetail> {
  Map<String, dynamic>? d;
  String err = '';
  Rec? row;

  @override
  void initState() {
    super.initState();
    tick.addListener(local);
    init();
  }

  @override
  void dispose() {
    tick.removeListener(local);
    super.dispose();
  }

  Future<void> init() async {
    try {
      final x = await tmdb('/movie/${widget.id}', {'append_to_response': 'videos', 'include_video_language': 'fa,en,null'});
      if ('${x['overview'] ?? ''}'.isEmpty) {
        try {
          final e = await tmdb('/movie/${widget.id}', {'language': 'en-US'});
          x['overview'] = e['overview'];
        } catch (_) {}
      }
      if (mounted) setState(() => d = x);
    } catch (_) {
      if (mounted) setState(() => err = 'دریافت اطلاعات ممکن نشد. اینترنت را بررسی کن');
    }
    await local();
  }

  Future<void> local() async {
    final r = await db.query('movies', where: 'id=?', whereArgs: [widget.id]);
    if (mounted) setState(() => row = r.isEmpty ? null : r.first);
  }

  @override
  Widget build(BuildContext context) {
    final x = d;
    if (x == null) {
      return Scaffold(appBar: AppBar(leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context))), body: Center(child: err.isEmpty ? const CircularProgressIndicator() : Text(err, style: const TextStyle(color: Colors.white54))));
    }
    bool on(String k) => row != null && row![k] == 1;
    final genres = ((x['genres'] as List?) ?? []).map((g) => '${g['name']}').toList();
    final rate = x['vote_average'] as num?;
    final yr = '${x['release_date'] ?? ''}';
    final rt = x['runtime'] as int?;
    final back = x['backdrop_path'] ?? x['poster_path'];
    Widget act(IconData i, IconData ia, String t, String k) => Expanded(
          child: InkWell(
            onTap: () => setMovie(x, k, on(k) ? 0 : 1),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(color: on(k) ? const Color(0x447C4DFF) : surf, borderRadius: BorderRadius.circular(12), border: Border.all(color: on(k) ? pri : const Color(0x14FFFFFF))),
              child: Column(children: [Icon(on(k) ? ia : i, color: on(k) ? pri : Colors.white70), const SizedBox(height: 4), Text(t, style: TextStyle(fontSize: 12, color: on(k) ? pri : Colors.white70))]),
            ),
          ),
        );
    return Scaffold(
      body: ListView(padding: EdgeInsets.zero, children: [
        Stack(children: [
          back == null ? Container(height: 260, color: surf) : Image.network('${imgBase}w780$back', height: 260, width: double.infinity, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(height: 260, color: surf)),
          Container(height: 260, decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x66000000), bg]))),
          SafeArea(child: Padding(padding: const EdgeInsets.all(6), child: IconButton(style: IconButton.styleFrom(backgroundColor: Colors.black54), icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)))),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${x['title']}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (yr.length >= 4) Text(fa(yr.substring(0, 4)), style: const TextStyle(color: Colors.white70)),
              if (rt != null && rt > 0) Text('${fa(rt)} دقیقه', style: const TextStyle(color: Colors.white70)),
              if (rate != null && rate > 0) Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: gold, borderRadius: BorderRadius.circular(6)), child: Text('TMDB ${fa(rate.toStringAsFixed(1).replaceAll('.', '٫'))}', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w800, fontSize: 12))),
            ]),
            const SizedBox(height: 12),
            if ('${x['overview'] ?? ''}'.isNotEmpty) Text('${x['overview']}', style: const TextStyle(height: 1.9, color: Colors.white70)),
            if (genres.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(spacing: 8, runSpacing: 6, children: [for (final g in genres) Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: pri)), child: Text(g, style: const TextStyle(color: pri, fontSize: 12)))])),
            const SizedBox(height: 18),
            Row(children: [
              act(Icons.check_circle_outline, Icons.check_circle, 'دیدم', 'watched'),
              const SizedBox(width: 8),
              act(Icons.bookmark_border, Icons.bookmark, 'لیست تماشا', 'watchlist'),
              const SizedBox(width: 8),
              act(Icons.favorite_border, Icons.favorite, 'علاقه‌مندی', 'fav'),
            ]),
            const SizedBox(height: 10),
            FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: pri, foregroundColor: Colors.white, minimumSize: const Size(double.infinity, 50)), onPressed: () => trailer(context, x), icon: const Icon(Icons.play_arrow), label: const Text('تماشای تریلر', style: TextStyle(fontWeight: FontWeight.w700))),
          ]),
        ),
      ]),
    );
  }
}
