import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

// Smakovic TV — قنوات مجانية قانونية فقط.
// القنوات الشغالة داخل التطبيق هي فقط اللي ليها بث رسمي مجاني مباشر (HLS)
// منشور من القناة نفسها. باقي القنوات معروضة بترددها على نايل سات ومتعلمة
// "غير متاحة أونلاين" لأن بثها الرسمي على منصاتها الخاصة أو الرسيفر فقط.
// مفيش أي روابط IPTV مقرصنة في التطبيق. المستخدم يقدر يستورد قائمة M3U
// بتاعته هو (اشتراكه الشخصي) من «قائمتي M3U» وبتتحفظ على جهازه بس.

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmakovicTvApp());
}

class Channel {
  final String name;
  final String category;
  final String freq; // تردد نايل سات (للقنوات الأصلية)
  final String? stream; // بث رسمي مجاني مباشر إن وجد
  final String? logo; // شعار من قائمة المستخدم (tvg-logo)
  final bool isUser; // من قائمة M3U الشخصية بتاعة المستخدم
  const Channel(this.name, this.category, this.freq,
      [this.stream, this.logo, this.isUser = false]);
  bool get playable => stream != null;
  // مفتاح المفضلة: قنوات المستخدم بنفس الاسم ما تتلخبطش مع الأصلية.
  String get favKey => isUser ? 'm3u|$name|${stream ?? ''}' : name;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'category': category,
        'freq': freq,
        if (stream != null) 'stream': stream,
      };

  static Channel? fromJson(Object? value) {
    if (value is! Map) return null;
    final name = (value['name'] ?? '').toString().trim();
    final category = (value['category'] ?? '').toString().trim();
    final freq = (value['freq'] ?? '').toString().trim();
    var stream = (value['stream'] ?? '').toString().trim();
    if (name.isEmpty || category.isEmpty || freq.isEmpty) return null;
    if (stream.isNotEmpty) {
      final uri = Uri.tryParse(stream);
      // روابط البث الرسمية الآمنة فقط؛ أي رابط غير HTTPS يتشال ويبقى التردد.
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        stream = '';
      }
    }
    return Channel(name, category, freq, stream.isEmpty ? null : stream);
  }
}

const String kCatMyList = 'قائمتي M3U 📂';
const String _kUserM3uKey = 'user_m3u_text';
const String _kUserM3uSourceKey = 'user_m3u_source';
const String _kUserM3uAtKey = 'user_m3u_at';

/// Parser لملف M3U بتاع المستخدم نفسه.
/// بيقرأ #EXTINF مع tvg-name و tvg-logo و group-title والاسم بعد الفاصلة،
/// والرابط في السطر اللي بعده. بيتجاهل التعليقات والأسطر الفاضية،
/// وبيقبل http و https لروابط قائمة المستخدم الشخصية بس.
List<Channel> parseM3u(String text) {
  final out = <Channel>[];
  final seen = <String>{};
  String? pendingName;
  String? pendingGroup;
  String? pendingLogo;
  final attrRe = RegExp(r'''([A-Za-z0-9_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');

  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF')) {
      final attrs = <String, String>{};
      for (final m in attrRe.allMatches(line)) {
        attrs[m.group(1)!.toLowerCase()] =
            (m.group(2) ?? m.group(3) ?? '').trim();
      }
      // الاسم بعد أول فاصلة بره علامات التنصيص.
      var displayName = '';
      var inQuotes = false;
      for (var i = 0; i < line.length; i++) {
        final ch = line[i];
        if (ch == '"') inQuotes = !inQuotes;
        if (ch == ',' && !inQuotes) {
          displayName = line.substring(i + 1).trim();
          break;
        }
      }
      pendingName = displayName.isNotEmpty
          ? displayName
          : (attrs['tvg-name'] ?? '').trim();
      pendingGroup = (attrs['group-title'] ?? '').trim();
      final logo = (attrs['tvg-logo'] ?? '').trim();
      final logoUri = Uri.tryParse(logo);
      pendingLogo = (logoUri != null &&
              (logoUri.scheme == 'http' || logoUri.scheme == 'https') &&
              logoUri.host.isNotEmpty)
          ? logo
          : null;
      continue;
    }
    if (line.startsWith('#EXTGRP:')) {
      pendingGroup = line.substring('#EXTGRP:'.length).trim();
      continue;
    }
    if (line.startsWith('#')) continue; // تعليقات وباقي الوسوم
    // سطر رابط القناة اللي قبلها.
    final uri = Uri.tryParse(line);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      pendingName = null;
      pendingGroup = null;
      pendingLogo = null;
      continue;
    }
    final name = (pendingName == null || pendingName!.isEmpty)
        ? 'قناة بدون اسم'
        : pendingName!;
    final group = (pendingGroup == null || pendingGroup!.isEmpty)
        ? 'قائمتي'
        : pendingGroup!;
    if (seen.add('$name|$line')) {
      out.add(Channel(name, group, 'من قائمتك', line, pendingLogo, true));
    }
    pendingName = null;
    pendingGroup = null;
    pendingLogo = null;
    if (out.length >= 5000) break;
  }
  return out;
}

// قائمة القنوات بتتحدث من ملف channels.json في ريبو البرنامج على GitHub
// (مجاني). لو الملف مش متاح لأي سبب، البرنامج بيشتغل بآخر نسخة محفوظة
// على الجهاز، ولو مفيش محفوظة بيشتغل بالقائمة المدمجة تحت.
const String kRemoteChannelsUrl =
    'https://raw.githubusercontent.com/assemshawky41-eng/Smakovic.TV/main/channels.json';
const String _kCacheJsonKey = 'channels_cache_json';
const String _kCacheAtKey = 'channels_cache_at';
const String _kCacheVersionKey = 'channels_cache_version';
const Duration _kAutoRefreshEvery = Duration(hours: 6);


const String kCatEgypt = 'مصرية ومنوعات';
const String kCatNile = 'باقات نايل';
const String kCatMovies = 'أفلام ومسلسلات';
const String kCatMbc = 'MBC وأجنبي';
const String kCatSports = 'رياضة';
const String kCatNews = 'أخبار ووثائقي';
const String kCatKids = 'أطفال وكرتون';
const String kCatReligion = 'دينية وقرآن';

const List<String> kCategories = [
  'الكل',
  'شغالة الآن ▶️',
  'المفضلة ⭐',
  kCatMyList,
  kCatEgypt,
  kCatNile,
  kCatMovies,
  kCatMbc,
  kCatSports,
  kCatNews,
  kCatKids,
  kCatReligion,
];

// روابط البث الرسمية المجانية المتحقق منها (HLS من القناة نفسها)
const String _sJazeera = 'https://live-hls-apps-aja-fa.getaj.net/AJA/01.m3u8';
const String _sSky = 'https://stream.skynewsarabia.com/hls/sna.m3u8';
const String _sArabiya =
    'https://live.alarabiya.net/alarabiapublish/alarabiya.smil/playlist.m3u8';
const String _sHadath =
    'https://live.alarabiya.net/alarabiapublish/alhadath.smil/playlist.m3u8';
const String _sQuran =
    'https://live.kwikmotion.com/sbaquranlive/quranpublish/quran.smil/playlist.m3u8';
const String _sSunnah =
    'https://live.kwikmotion.com/sbasunnahlive/sunnahpublish/sunnah.smil/playlist.m3u8';

const List<Channel> kEmbeddedChannels = [
  // 1) مصرية عامة ومنوعات
  Channel('ON E', kCatEgypt, '11861 رأسي V'),
  Channel('ON Drama', kCatEgypt, '11861 رأسي V'),
  Channel('DMC', kCatEgypt, '12092 رأسي V'),
  Channel('DMC Drama', kCatEgypt, '12092 رأسي V'),
  Channel('CBC', kCatEgypt, '11785 رأسي V'),
  Channel('CBC Drama', kCatEgypt, '11785 رأسي V'),
  Channel('CBC سفرة', kCatEgypt, '11785 رأسي V'),
  Channel('الحياة', kCatEgypt, '12206 رأسي V'),
  Channel('الحياة دراما', kCatEgypt, '12206 رأسي V'),
  Channel('النهار', kCatEgypt, '11785 رأسي V'),
  Channel('النهار دراما', kCatEgypt, '11785 رأسي V'),
  Channel('صدى البلد', kCatEgypt, '11823 رأسي V'),
  Channel('MBC مصر 1', kCatEgypt, '11470 رأسي V'),
  Channel('MBC مصر 2', kCatEgypt, '12015 رأسي V'),
  Channel('القاهرة والناس 1', kCatEgypt, '11765 أفقي H'),
  Channel('القاهرة والناس 2', kCatEgypt, '11765 أفقي H'),
  Channel('الأولى المصرية', kCatEgypt, '11765 أفقي H'),
  Channel('الثانية المصرية', kCatEgypt, '11765 أفقي H'),
  Channel('الفضائية المصرية', kCatEgypt, '11843 أفقي H'),
  Channel('ماسبيرو زمان', kCatEgypt, '11843 أفقي H'),
  // 2) باقات نايل
  Channel('نايل دراما', kCatNile, '11843 أفقي H'),
  Channel('نايل سينما', kCatNile, '11843 أفقي H'),
  Channel('نايل كوميدي', kCatNile, '11843 أفقي H'),
  Channel('نايل لايف', kCatNile, '11843 أفقي H'),
  Channel('نايل سبورت', kCatNile, '11843 أفقي H'),
  Channel('نايل ثقافية', kCatNile, '11843 أفقي H'),
  Channel('نايل للأخبار', kCatNile, '11843 أفقي H'),
  // 3) أفلام ومسلسلات
  Channel('روتانا سينما', kCatMovies, '12226 أفقي H'),
  Channel('روتانا كلاسيك', kCatMovies, '11296 أفقي H'),
  Channel('روتانا كوميدي', kCatMovies, '12226 أفقي H'),
  Channel('روتانا دراما', kCatMovies, '12226 أفقي H'),
  Channel('روتانا موسيقى', kCatMovies, '11296 أفقي H'),
  Channel('زي ألوان Zee Alwan', kCatMovies, '11277 رأسي V'),
  Channel('زي أفلام Zee Aflam', kCatMovies, '11678 رأسي V'),
  Channel('ميلودي أفلام', kCatMovies, '10853 أفقي H'),
  // 4) MBC وأجنبي
  Channel('MBC 1', kCatMbc, '11470 رأسي V'),
  Channel('MBC 2', kCatMbc, '11559 رأسي V'),
  Channel('MBC 3', kCatMbc, '11470 رأسي V'),
  Channel('MBC 4', kCatMbc, '11559 رأسي V'),
  Channel('MBC Action', kCatMbc, '11470 رأسي V'),
  Channel('MBC Max', kCatMbc, '11559 رأسي V'),
  Channel('MBC Drama', kCatMbc, '11470 رأسي V'),
  Channel('MBC Bollywood', kCatMbc, '11559 رأسي V'),
  Channel('Dubai One دبي ون', kCatMbc, '11785 رأسي V'),
  Channel('Mix ميكس', kCatMbc, '11843 أفقي H'),
  Channel('Mix One', kCatMbc, '11938 رأسي V'),
  Channel('Mix Hollywood', kCatMbc, '11843 أفقي H'),
  // 5) رياضة
  Channel('ON Time Sports 1', kCatSports, '11861 رأسي V'),
  Channel('ON Time Sports 2', kCatSports, '11861 رأسي V'),
  Channel('الأهلي', kCatSports, '11747 رأسي V'),
  Channel('الزمالك', kCatSports, '11382 أفقي H'),
  Channel('أبوظبي الرياضية 1', kCatSports, '11411 أفقي H'),
  Channel('أبوظبي الرياضية 2', kCatSports, '11411 أفقي H'),
  Channel('دبي الرياضية 1', kCatSports, '11785 رأسي V'),
  Channel('دبي الرياضية 2', kCatSports, '12322 رأسي V'),
  Channel('الكأس 1', kCatSports, '11919 أفقي H'),
  Channel('الكأس 2', kCatSports, '11919 أفقي H'),
  Channel('الكأس 3', kCatSports, '11919 أفقي H'),
  Channel('الكأس 4', kCatSports, '11919 أفقي H'),
  // 6) أخبار ووثائقي
  Channel('القاهرة الإخبارية', kCatNews, '11747 رأسي V'),
  Channel('إكسترا نيوز', kCatNews, '12092 رأسي V'),
  Channel('الوثائقية', kCatNews, '11747 رأسي V'),
  Channel('العربية', kCatNews, '11747 رأسي V', _sArabiya),
  Channel('العربية الحدث', kCatNews, '11747 رأسي V', _sHadath),
  Channel('سكاي نيوز عربية', kCatNews, '11977 رأسي V', _sSky),
  Channel('الجزيرة', kCatNews, '10971 رأسي V', _sJazeera),
  Channel('ناشيونال جيوغرافيك أبوظبي', kCatNews, '11411 أفقي H'),
  // 7) أطفال
  Channel('Cartoon Network بالعربية', kCatKids, '11277 رأسي V'),
  Channel('سبيستون Spacetoon', kCatKids, '11785 رأسي V'),
  Channel('طيور الجنة', kCatKids, '11277 رأسي V'),
  Channel('كراميش', kCatKids, '11430 رأسي V'),
  Channel('وناسة بيبي', kCatKids, '11430 رأسي V'),
  Channel('ماجد للأطفال', kCatKids, '11411 أفقي H'),
  // 8) دينية
  Channel('القرآن الكريم السعودية', kCatReligion, '12149 أفقي H', _sQuran),
  Channel('السنة النبوية', kCatReligion, '12149 أفقي H', _sSunnah),
  Channel('مصر قرآن كريم', kCatReligion, '10853 أفقي H'),
  Channel('اقرأ', kCatReligion, '12034 أفقي H'),
  Channel('الرسالة', kCatReligion, '11296 أفقي H'),
];

class SmakovicTvApp extends StatelessWidget {
  const SmakovicTvApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smakovic TV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B1220),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF22C55E),
          secondary: Color(0xFFF59E0B),
          surface: Color(0xFF16213A),
        ),
      ),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String _category = 'شغالة الآن ▶️';
  String _query = '';
  Set<String> _favorites = <String>{};
  final TextEditingController _search = TextEditingController();

  // القائمة الحالية: تبدأ بالمدمجة، ثم آخر نسخة محفوظة، ثم تحديث أونلاين.
  List<Channel> _channels = kEmbeddedChannels;
  bool _updating = false;
  String _updateStatus = 'القائمة المدمجة داخل البرنامج';
  String? _listVersion;
  bool _remoteLoaded = false;
  Timer? _autoRefreshTimer;

  // قنوات قائمة M3U الشخصية المستوردة (محفوظة على الجهاز).
  List<Channel> _userChannels = <Channel>[];
  String? _userM3uSource;
  DateTime? _userM3uAt;

  @override
  void initState() {
    super.initState();
    _loadFavorites();
    _loadUserM3u();
    _loadCachedChannels();
    // تحديث تلقائي كل ما البرنامج يفتح، وكل ٦ ساعات وهو مفتوح.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshChannels(manual: false);
    });
    _autoRefreshTimer = Timer.periodic(
      _kAutoRefreshEvery,
      (_) => _refreshChannels(manual: false),
    );
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  List<Channel> get _allChannels => <Channel>[..._channels, ..._userChannels];

  List<String> get _categories {
    final present = _allChannels.map((c) => c.category).toSet();
    final known = kCategories
        .where((c) =>
            c == 'الكل' ||
            c == 'شغالة الآن ▶️' ||
            c == 'المفضلة ⭐' ||
            c == kCatMyList ||
            present.contains(c))
        .toList();
    final extra = present.where((c) => !known.contains(c)).toList()..sort();
    return <String>[...known, ...extra];
  }

  List<Channel>? _parseChannelList(String body) {
    try {
      final decoded = jsonDecode(body);
      Object? rawList;
      if (decoded is Map) {
        rawList = decoded['channels'];
      } else if (decoded is List) {
        rawList = decoded;
      }
      if (rawList is! List) return null;
      final seen = <String>{};
      final out = <Channel>[];
      for (final item in rawList) {
        final ch = Channel.fromJson(item);
        if (ch == null) continue;
        final key = '${ch.category}|${ch.name}';
        if (!seen.add(key)) continue;
        out.add(ch);
        if (out.length >= 2000) break;
      }
      // حماية: تحديث ناقص أو بايظ ما يبوظش القائمة الشغالة.
      if (out.length < 10) return null;
      return out;
    } catch (_) {
      return null;
    }
  }

  String? _parseVersion(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final v = (decoded['version'] ?? decoded['updatedAt'] ?? '')
            .toString()
            .trim();
        return v.isEmpty ? null : v;
      }
    } catch (_) {}
    return null;
  }

  String _formatDateTime(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}/${two(dt.month)}/${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}';
  }

  Future<void> _loadCachedChannels() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final body = prefs.getString(_kCacheJsonKey);
      if (body == null || body.isEmpty) return;
      final parsed = _parseChannelList(body);
      if (parsed == null || !mounted || _remoteLoaded) return;
      final atMs = prefs.getInt(_kCacheAtKey);
      setState(() {
        _channels = parsed;
        _listVersion = prefs.getString(_kCacheVersionKey);
        _updateStatus = atMs == null
            ? 'آخر قائمة محفوظة على الجهاز'
            : 'آخر تحديث: ${_formatDateTime(DateTime.fromMillisecondsSinceEpoch(atMs))}';
      });
    } catch (_) {
      // النسخة المدمجة تفضل شغالة.
    }
  }

  Future<void> _refreshChannels({required bool manual}) async {
    if (_updating) return;
    if (mounted) setState(() => _updating = true);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final uri = Uri.parse(kRemoteChannelsUrl).replace(queryParameters: {
        't': DateTime.now().millisecondsSinceEpoch.toString(),
      });
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 20));
      final parsed = _parseChannelList(body);
      if (parsed == null) throw const FormatException('bad channel list');
      final version = _parseVersion(body);
      final now = DateTime.now();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kCacheJsonKey, body);
      await prefs.setInt(_kCacheAtKey, now.millisecondsSinceEpoch);
      if (version != null) {
        await prefs.setString(_kCacheVersionKey, version);
      } else {
        await prefs.remove(_kCacheVersionKey);
      }
      if (!mounted) return;
      setState(() {
        _remoteLoaded = true;
        _channels = parsed;
        _listVersion = version;
        _updateStatus = 'آخر تحديث: ${_formatDateTime(now)}';
        if (!_categories.contains(_category)) _category = 'الكل';
      });
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('اتحدثت القنوات ✅ ${parsed.length} قناة')),
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _updateStatus = _channels == kEmbeddedChannels
            ? 'مفيش تحديث أونلاين دلوقتي • شغال بالقائمة المدمجة'
            : 'مفيش تحديث أونلاين دلوقتي • شغال بآخر قائمة محفوظة';
      });
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'التحديث ما وصلش، القائمة الحالية شغالة زي ما هي')),
        );
      }
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _updating = false);
    }
  }

  Future<void> _loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _favorites = (prefs.getStringList('favorites') ?? <String>[]).toSet();
    });
  }

  Future<void> _toggleFavorite(Channel ch) async {
    setState(() {
      if (_favorites.contains(ch.favKey)) {
        _favorites.remove(ch.favKey);
      } else {
        _favorites.add(ch.favKey);
      }
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('favorites', _favorites.toList());
  }

  List<Channel> get _visible {
    Iterable<Channel> list = _allChannels;
    if (_category == 'شغالة الآن ▶️') {
      list = list.where((c) => c.playable);
    } else if (_category == 'المفضلة ⭐') {
      list = list.where((c) => _favorites.contains(c.favKey));
    } else if (_category == kCatMyList) {
      list = list.where((c) => c.isUser);
    } else if (_category != 'الكل') {
      list = list.where((c) => c.category == _category);
    }
    final q = _query.trim();
    if (q.isNotEmpty) {
      list = list.where((c) =>
          c.name.contains(q) || c.freq.contains(q) || c.category.contains(q));
    }
    final out = list.toList()
      ..sort((a, b) {
        if (a.playable != b.playable) return a.playable ? -1 : 1;
        return a.name.compareTo(b.name);
      });
    return out;
  }

  Future<void> _loadUserM3u() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final text = prefs.getString(_kUserM3uKey);
      if (text == null || text.isEmpty || !mounted) return;
      final parsed = parseM3u(text);
      if (parsed.isEmpty) return;
      final atMs = prefs.getInt(_kUserM3uAtKey);
      setState(() {
        _userChannels = parsed;
        _userM3uSource = prefs.getString(_kUserM3uSourceKey);
        _userM3uAt = atMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(atMs);
      });
    } catch (_) {
      // القائمة الأصلية تفضل شغالة.
    }
  }

  Future<void> _openMyList() async {
    final result = await Navigator.of(context).push<M3uImportResult>(
      MaterialPageRoute(
        builder: (_) => M3uImportPage(
          currentCount: _userChannels.length,
          currentSource: _userM3uSource,
          currentAt: _userM3uAt == null
              ? null
              : _formatDateTime(_userM3uAt!),
        ),
      ),
    );
    if (result == null || !mounted) return;
    final prefs = await SharedPreferences.getInstance();
    if (result.delete) {
      await prefs.remove(_kUserM3uKey);
      await prefs.remove(_kUserM3uSourceKey);
      await prefs.remove(_kUserM3uAtKey);
      if (!mounted) return;
      setState(() {
        _userChannels = <Channel>[];
        _userM3uSource = null;
        _userM3uAt = null;
        if (_category == kCatMyList) _category = 'شغالة الآن ▶️';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اتمسحت قائمتك M3U من الجهاز 🗑️')),
      );
      return;
    }
    final now = DateTime.now();
    await prefs.setString(_kUserM3uKey, result.rawText);
    await prefs.setString(_kUserM3uSourceKey, result.source);
    await prefs.setInt(_kUserM3uAtKey, now.millisecondsSinceEpoch);
    if (!mounted) return;
    setState(() {
      _userChannels = result.channels;
      _userM3uSource = result.source;
      _userM3uAt = now;
      _category = kCatMyList;
      _query = '';
      _search.clear();
    });
    final hasExample = result.channels
        .any((c) => (c.stream ?? '').contains('example.com'));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(hasExample
            ? 'اتضافت ${result.channels.length} قناة ✅ بس دي روابط وهمية تجريبية (example.com) مش هتشتغل، حط روابط اشتراكك الحقيقية مكانها'
            : 'اتضافت قائمتك ✅ ${result.channels.length} قناة'),
        duration: const Duration(seconds: 6),
      ),
    );
  }

  void _open(Channel ch) {
    if (ch.playable) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PlayerPage(channel: ch)),
      );
    } else {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ch.name),
          content: Text(
            'القناة دي مالهاش بث رسمي مجاني مباشر داخل التطبيق حاليًا.\n\n'
            '📡 ترددها على نايل سات: ${ch.freq}\n'
            'معدل الترميز: 27500\n\n'
            'تقدر تشوفها على الرسيفر بالتردد ده، أو على المنصة الرسمية للقناة.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('تمام'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final channels = _visible;
    final playableCount = _channels.where((c) => c.playable).length;
    final width = MediaQuery.of(context).size.width;
    final columns = width > 1100 ? 5 : (width > 700 ? 4 : (width > 450 ? 3 : 2));
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1220),
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset('assets/logo.png',
                  width: 42, height: 42, fit: BoxFit.cover),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Smakovic TV 📺',
                      style: TextStyle(fontWeight: FontWeight.w900)),
                  Text('قنوات مجانية قانونية • بث رسمي مباشر',
                      style: TextStyle(fontSize: 12, color: Colors.white70)),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'قائمتي M3U',
            onPressed: _openMyList,
            icon: const Icon(Icons.folder_open),
          ),
          IconButton(
            tooltip: 'تحديث القنوات',
            onPressed:
                _updating ? null : () => _refreshChannels(manual: true),
            icon: _updating
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'دوّر على قناة أو تردد…',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                      ),
                filled: true,
                fillColor: const Color(0xFF16213A),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          SizedBox(
            height: 52,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _categories.length,
              itemBuilder: (context, i) {
                final cat = _categories[i];
                final selected = cat == _category;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  child: ChoiceChip(
                    label: Text(cat),
                    selected: selected,
                    onSelected: (_) => setState(() => _category = cat),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                const Icon(Icons.live_tv, size: 18, color: Color(0xFF22C55E)),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$playableCount قنوات شغالة بث رسمي مباشر من أصل ${_channels.length} قناة • الباقي بتردده على نايل سات',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 13),
                      ),
                      Text(
                        _updating
                            ? 'بيحدّث القنوات أونلاين…'
                            : '🔄 $_updateStatus'
                                '${_listVersion == null ? '' : ' • نسخة القائمة: $_listVersion'}',
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: _updating
                      ? null
                      : () => _refreshChannels(manual: true),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('تحديث'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _openMyList,
                    icon: const Icon(Icons.folder_open),
                    label: Text(_userChannels.isEmpty
                        ? 'قائمتي M3U 📂 ضيف قائمتك'
                        : 'قائمتي M3U 📂 ${_userChannels.length} قناة'),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: channels.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _category == kCatMyList
                                ? 'لسه ما ضفتش قائمتك 📂\nدوس الزرار وحط ملف M3U بتاع اشتراكك'
                                : 'مفيش قنوات هنا لسه ⭐\nضيف قنواتك للمفضلة من النجمة',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                          if (_category == kCatMyList) ...[
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              onPressed: _openMyList,
                              icon: const Icon(Icons.folder_open),
                              label: const Text('قائمتي M3U 📂'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(14),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 1.05,
                    ),
                    itemCount: channels.length,
                    itemBuilder: (context, i) {
                      final ch = channels[i];
                      final fav = _favorites.contains(ch.favKey);
                      return Card(
                        color: const Color(0xFF16213A),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                          side: BorderSide(
                            color: ch.playable
                                ? const Color(0xFF22C55E)
                                : Colors.white12,
                            width: ch.playable ? 1.6 : 1,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          autofocus: i == 0,
                          onTap: () => _open(ch),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (ch.logo != null)
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.network(
                                          ch.logo!,
                                          width: 38,
                                          height: 38,
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, __, ___) => Icon(
                                            ch.playable
                                                ? Icons.play_circle_fill
                                                : Icons.satellite_alt,
                                            color: const Color(0xFF22C55E),
                                            size: 30,
                                          ),
                                        ),
                                      )
                                    else
                                      Icon(
                                        ch.playable
                                            ? Icons.play_circle_fill
                                            : Icons.satellite_alt,
                                        color: ch.playable
                                            ? const Color(0xFF22C55E)
                                            : Colors.white54,
                                        size: 30,
                                      ),
                                    const Spacer(),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(
                                        fav ? Icons.star : Icons.star_border,
                                        color: fav
                                            ? const Color(0xFFF59E0B)
                                            : Colors.white54,
                                      ),
                                      onPressed: () => _toggleFavorite(ch),
                                    ),
                                  ],
                                ),
                                const Spacer(),
                                Text(
                                  ch.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800, fontSize: 16),
                                ),
                                const SizedBox(height: 4),
                                Text(ch.category,
                                    style: const TextStyle(
                                        color: Colors.white60, fontSize: 12)),
                                Text(ch.isUser ? '📂 من قائمتك' : '📡 ${ch.freq}',
                                    style: const TextStyle(
                                        color: Colors.white60, fontSize: 12)),
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: ch.playable
                                        ? const Color(0xFF14532D)
                                        : const Color(0xFF334155),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    ch.isUser
                                        ? 'من قائمتك ▶️'
                                        : (ch.playable
                                            ? 'بث مباشر ▶️'
                                            : 'غير متاحة أونلاين'),
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class PlayerPage extends StatefulWidget {
  final Channel channel;
  const PlayerPage({super.key, required this.channel});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? _controller;
  bool _loading = true;
  String? _error;
  bool _showControls = true;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
      DeviceOrientation.portraitUp,
    ]);
    _start();
  }

  Future<void> _start() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final old = _controller;
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(widget.channel.stream!),
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
    );
    _controller = controller;
    await old?.dispose();
    try {
      await controller.initialize().timeout(const Duration(seconds: 30));
      await controller.setLooping(false);
      await controller.play();
      if (!mounted) return;
      setState(() => _loading = false);
      _armHide();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        final streamUrl = widget.channel.stream ?? '';
        _error = streamUrl.contains('example.com')
            ? 'الرابط ده وهمي تجريبي (example.com) ومش رابط بث حقيقي.\nحط رابط قناتك الحقيقي من اشتراكك مكان الرابط الوهمي في ملف M3U.'
            : (widget.channel.isUser
                ? 'البث ما اشتغلش دلوقتي. اتأكد إن رابط القناة في قائمتك شغال وإن اشتراكك لسه ساري، وبعدين حاول تاني.'
                : 'البث ما اشتغلش دلوقتي. ممكن يكون مقيد في بلدك أو الرابط اتغير.');
      });
    }
  }

  void _armHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showControls = false);
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _armHide();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _controller?.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: _toggleControls,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (ready)
              Center(
                child: AspectRatio(
                  aspectRatio: controller.value.aspectRatio == 0
                      ? 16 / 9
                      : controller.value.aspectRatio,
                  child: VideoPlayer(controller),
                ),
              ),
            if (_loading)
              const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 14),
                    Text('بيحمّل البث المباشر…'),
                  ],
                ),
              ),
            if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, size: 52),
                      const SizedBox(height: 12),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _start,
                        icon: const Icon(Icons.refresh),
                        label: const Text('حاول تاني'),
                      ),
                    ],
                  ),
                ),
              ),
            if (_showControls)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 28, 16, 14),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back),
                        onPressed: () => Navigator.pop(context),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.channel.name,
                                style: const TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w900)),
                            Text(
                                widget.channel.isUser
                                    ? 'من قائمتك M3U 📂 • ${widget.channel.category}'
                                    : 'بث رسمي مباشر • نايل سات ${widget.channel.freq}',
                                style: const TextStyle(color: Colors.white70)),
                          ],
                        ),
                      ),
                      const Chip(
                        label: Text('LIVE 🔴'),
                        backgroundColor: Color(0xFF7F1D1D),
                      ),
                    ],
                  ),
                ),
              ),
            if (_showControls && ready)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 26),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton.filled(
                        iconSize: 34,
                        icon: Icon(controller.value.isPlaying
                            ? Icons.pause
                            : Icons.play_arrow),
                        onPressed: () async {
                          if (controller.value.isPlaying) {
                            await controller.pause();
                          } else {
                            await controller.play();
                          }
                          if (mounted) setState(() {});
                          _armHide();
                        },
                      ),
                      const SizedBox(width: 14),
                      IconButton.filledTonal(
                        iconSize: 28,
                        icon: const Icon(Icons.refresh),
                        onPressed: _start,
                      ),
                      const SizedBox(width: 14),
                      IconButton.filledTonal(
                        iconSize: 28,
                        icon: Icon(controller.value.volume == 0
                            ? Icons.volume_off
                            : Icons.volume_up),
                        onPressed: () async {
                          await controller
                              .setVolume(controller.value.volume == 0 ? 1 : 0);
                          if (mounted) setState(() {});
                          _armHide();
                        },
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}


class M3uImportResult {
  final List<Channel> channels;
  final String rawText;
  final String source;
  final bool delete;
  const M3uImportResult({
    required this.channels,
    required this.rawText,
    required this.source,
    this.delete = false,
  });
}

/// صفحة «قائمتي M3U»: المستخدم يلصق ملف M3U بتاع اشتراكه أو يحط رابطه.
/// القائمة بتتحفظ على الجهاز بس، ومفيش أي روابط جاهزة من البرنامج.
class M3uImportPage extends StatefulWidget {
  final int currentCount;
  final String? currentSource;
  final String? currentAt;
  const M3uImportPage({
    super.key,
    required this.currentCount,
    this.currentSource,
    this.currentAt,
  });
  @override
  State<M3uImportPage> createState() => _M3uImportPageState();
}

class _M3uImportPageState extends State<M3uImportPage> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _paste = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _paste.dispose();
    super.dispose();
  }

  void _finish(String text, String source) {
    final channels = parseM3u(text);
    if (channels.isEmpty) {
      setState(() {
        _loading = false;
        _error =
            'ما لقيناش قنوات في الملف ده. اتأكد إنه ملف M3U وفيه سطر #EXTINF وبعده رابط القناة.';
      });
      return;
    }
    Navigator.of(context).pop(
      M3uImportResult(channels: channels, rawText: text, source: source),
    );
  }

  Future<void> _importFromUrl() async {
    final urlText = _url.text.trim();
    final uri = Uri.tryParse(urlText);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      setState(() => _error = 'حط رابط ملف M3U صح بيبدأ بـ http أو https');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'SmakovicTV/1.0');
      final response =
          await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 30));
      if (body.length > 8 * 1024 * 1024) {
        throw const FormatException('file too large');
      }
      if (!mounted) return;
      _finish(body, 'رابط M3U');
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'ما قدرناش نجيب الملف من الرابط ده. اتأكد إن الرابط شغال وإن النت واصل، أو الصق محتوى الملف تحت.';
      });
    } finally {
      client.close(force: true);
    }
  }

  void _importFromPaste() {
    final text = _paste.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'الصق محتوى ملف M3U الأول');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    _finish(text, 'ملف ملصوق');
  }

  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف قائمتك؟'),
        content: Text(
            'هيتمسح ${widget.currentCount} قناة من قائمتك المحفوظة على الجهاز. القنوات الأصلية مش هتتأثر.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('لأ'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('امسح'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      Navigator.of(context).pop(const M3uImportResult(
        channels: <Channel>[],
        rawText: '',
        source: '',
        delete: true,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1220),
        title: const Text('قائمتي M3U 📂'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'ضيف قائمة القنوات بتاعتك انت (اشتراكك الشخصي) واشتغل بيها جوه البرنامج. القائمة بتتحفظ على جهازك بس.',
            style: TextStyle(color: Colors.white70, height: 1.5),
          ),
          if (widget.currentCount > 0) ...[
            const SizedBox(height: 12),
            Card(
              color: const Color(0xFF16213A),
              child: ListTile(
                leading: const Icon(Icons.folder_open,
                    color: Color(0xFF22C55E)),
                title: Text('قائمتك الحالية: ${widget.currentCount} قناة'),
                subtitle: Text(
                  '${widget.currentSource ?? ''}'
                  '${widget.currentAt == null ? '' : ' • اتضافت ${widget.currentAt}'}'
                  '\nأي استيراد جديد هيستبدلها.',
                ),
                trailing: IconButton(
                  tooltip: 'حذف قائمتي',
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  onPressed: _loading ? null : _confirmDelete,
                ),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Card(
              color: const Color(0xFF7F1D1D),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_error!),
              ),
            ),
          ],
          const SizedBox(height: 20),
          const Text('١) رابط ملف M3U بتاع اشتراكك',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 8),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              hintText: 'https://…/playlist.m3u',
              filled: true,
              fillColor: const Color(0xFF16213A),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _loading ? null : _importFromUrl,
            icon: _loading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  )
                : const Icon(Icons.cloud_download),
            label: const Text('هات القائمة من الرابط'),
          ),
          const SizedBox(height: 24),
          const Text('٢) أو الصق محتوى ملف M3U كله هنا',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 8),
          TextField(
            controller: _paste,
            minLines: 7,
            maxLines: 12,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              hintText: '#EXTM3U\n#EXTINF:-1 group-title="أخبار",الجزيرة\nhttps://…',
              filled: true,
              fillColor: const Color(0xFF16213A),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _loading ? null : _importFromPaste,
            icon: const Icon(Icons.content_paste_go),
            label: const Text('استيراد القائمة الملصوقة ✅'),
          ),
          const SizedBox(height: 16),
          const Text(
            'ملحوظة: الروابط الوهمية زي example.com دي أمثلة بس ومش هتشتغل. حط روابط قنواتك الحقيقية من اشتراكك مكانها.',
            style: TextStyle(color: Colors.white54, height: 1.5),
          ),
        ],
      ),
    );
  }
}
