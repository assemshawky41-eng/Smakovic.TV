import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'package:file_picker/file_picker.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

// Smakovic TV — قنوات مجانية قانونية فقط.
// القنوات الشغالة داخل التطبيق هي فقط اللي ليها بث رسمي مجاني مباشر (HLS)
// منشور من القناة نفسها. باقي القنوات معروضة بترددها على نايل سات ومتعلمة
// "غير متاحة أونلاين" لأن بثها الرسمي على منصاتها الخاصة أو الرسيفر فقط.
// مفيش أي روابط IPTV مقرصنة في التطبيق. المستخدم يقدر يستورد قائمة M3U
// بتاعته هو (اشتراكه الشخصي) من «قائمتي M3U»، أو يدخل بيانات اشتراكه
// Xtream Codes بنفسه من «IPTV اشتراكي» (قنوات/أفلام/مسلسلات/EPG)،
// وكل ده بيتحفظ على جهازه بس. مفيش أي سيرفر أو حساب جاهز في الكود.

/// هيدرز طلبات البث: سيرفرات IPTV كتير بترفض User-Agent الافتراضي
/// بتاع المشغل وبتقبل بتاع VLC، فبنستخدمه عشان القناة تشتغل زي
/// ما بتشتغل في برامج M3U التانية. إعادة التوجيه بيتبعها المشغل نفسه.
const Map<String, String> _kStreamHeaders = <String, String>{
  'User-Agent': 'VLC/3.0.20 LibVLC/3.0.20',
  'Accept': '*/*',
  'Connection': 'keep-alive',
};


const String kAppVersion = '1.7.3+30';

/// قناة فتح ملفات M3U/M3U8 من مدير ملفات أندرويد (من غير مكتبات):
/// MainActivity بيبعت الملف/الرابط اللي اتفتح بيه البرنامج،
/// سواء عند أول فتح (cold) أو وهو شغال (warm).
const MethodChannel _kOpenFileChannel =
    MethodChannel('smakovic_tv/open_file');

/// قناة صورة داخل صورة (PiP) على أندرويد 8+، من غير مكتبات:
/// MainActivity بيدخل PiP وبيبلغنا لما الشباك يفتح/يقفل،
/// والتشغيل بيكمل في نفس المشغل من غير إعادة تحميل.
const MethodChannel _kPipChannel = MethodChannel('smakovic_tv/pip');

/// إعدادات البرنامج كلها، محفوظة على الجهاز وبتتطبق فعلًا في
/// المشغل والشاشات. أي تغيير بيبعت إشعار عشان الشاشات المفتوحة تتحدث.
class AppSettings {
  static final AppSettings instance = AppSettings._();
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  AppSettings._();

  bool watermarkOn = true;
  double watermarkOpacity = 0.38;
  double watermarkScale = 1.0;
  bool keepScreenOn = true;
  bool autoReconnect = true;
  int reconnectAttempts = 5;
  String streamFormat = 'auto'; // auto | mp4 | m3u8 | ts
  String bufferMode = 'auto'; // small | auto | large (مهلة البدء والبفر)
  bool autoFullscreen = false;
  bool pipAuto = true; // صورة داخل صورة تلقائيًا عند الخروج
  String defaultQuality = 'auto'; // auto | highest | lowest
  bool autoUpdateChannels = true;
  double fontScale = 1.0;
  int gridDelta = 0; // -1 كروت أكبر، 0 عادي، 1 كروت أصغر
  bool rtl = true;
  String themeName = 'midnight'; // midnight|emerald|royal|sunset|mono
  bool tvMode = false;
  bool resumeLastChannel = false;
  bool fastZap = true;
  bool signalCheck = true; // مؤشر إشارة القنوات 📶
  String legacyMode = 'auto'; // auto | on | off (أجهزة قديمة/ضعيفة)

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      watermarkOn = prefs.getBool('set_watermark_on') ?? true;
      watermarkOpacity =
          (prefs.getDouble('set_watermark_opacity') ?? 0.38).clamp(0.05, 0.9);
      watermarkScale =
          (prefs.getDouble('set_watermark_scale') ?? 1.0).clamp(0.5, 1.8);
      keepScreenOn = prefs.getBool('set_keep_screen_on') ?? true;
      autoReconnect = prefs.getBool('set_auto_reconnect') ?? true;
      reconnectAttempts =
          (prefs.getInt('set_reconnect_attempts') ?? 5).clamp(0, 10);
      streamFormat = prefs.getString('set_stream_format') ?? 'auto';
      bufferMode = prefs.getString('set_buffer_mode') ?? 'auto';
      autoFullscreen = prefs.getBool('set_auto_fullscreen') ?? false;
      pipAuto = prefs.getBool('set_pip_auto') ?? true;
      defaultQuality = prefs.getString('set_default_quality') ?? 'auto';
      autoUpdateChannels = prefs.getBool('set_auto_update') ?? true;
      fontScale = (prefs.getDouble('set_font_scale') ?? 1.0).clamp(0.85, 1.3);
      gridDelta = (prefs.getInt('set_grid_delta') ?? 0).clamp(-1, 1);
      rtl = prefs.getBool('set_rtl') ?? true;
      themeName = prefs.getString('set_theme') ?? 'midnight';
      tvMode = prefs.getBool('set_tv_mode') ?? false;
      resumeLastChannel = prefs.getBool('set_resume_last') ?? false;
      fastZap = prefs.getBool('set_fast_zap') ?? true;
      signalCheck = prefs.getBool('set_signal_check') ?? true;
      legacyMode = prefs.getString('set_legacy_mode') ?? 'auto';
    } catch (_) {}
  }

  Timer? _saveTimer;
  Future<void> save() async {
    revision.value++;
    // تجميع الحفظ: تغييرات متتالية سريعة (سلايدر/اختيارات) بتتكتب
    // مرة واحدة بدل عشرين كتابة SharedPreferences كل مرة.
    _saveTimer?.cancel();
    final done = Completer<void>();
    _saveTimer = Timer(const Duration(milliseconds: 150), () async {
      await _saveNow();
      if (!done.isCompleted) done.complete();
    });
    return done.future;
  }

  Future<void> _saveNow() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('set_watermark_on', watermarkOn);
      await prefs.setDouble('set_watermark_opacity', watermarkOpacity);
      await prefs.setDouble('set_watermark_scale', watermarkScale);
      await prefs.setBool('set_keep_screen_on', keepScreenOn);
      await prefs.setBool('set_auto_reconnect', autoReconnect);
      await prefs.setInt('set_reconnect_attempts', reconnectAttempts);
      await prefs.setString('set_stream_format', streamFormat);
      await prefs.setString('set_buffer_mode', bufferMode);
      await prefs.setBool('set_auto_fullscreen', autoFullscreen);
      await prefs.setBool('set_pip_auto', pipAuto);
      await prefs.setString('set_default_quality', defaultQuality);
      await prefs.setBool('set_auto_update', autoUpdateChannels);
      await prefs.setDouble('set_font_scale', fontScale);
      await prefs.setInt('set_grid_delta', gridDelta);
      await prefs.setBool('set_rtl', rtl);
      await prefs.setString('set_theme', themeName);
      await prefs.setBool('set_tv_mode', tvMode);
      await prefs.setBool('set_resume_last', resumeLastChannel);
      await prefs.setBool('set_fast_zap', fastZap);
      await prefs.setBool('set_signal_check', signalCheck);
      await prefs.setString('set_legacy_mode', legacyMode);
    } catch (_) {}
  }

  Future<void> reset() async {
    watermarkOn = true;
    watermarkOpacity = 0.38;
    watermarkScale = 1.0;
    keepScreenOn = true;
    autoReconnect = true;
    reconnectAttempts = 5;
    streamFormat = 'auto';
    bufferMode = 'auto';
    autoFullscreen = false;
    pipAuto = true;
    defaultQuality = 'auto';
    autoUpdateChannels = true;
    fontScale = 1.0;
    gridDelta = 0;
    rtl = true;
    themeName = 'midnight';
    tvMode = false;
    resumeLastChannel = false;
    fastZap = true;
    signalCheck = true;
    legacyMode = 'auto';
    await save();
  }
}


/// بيانات الجهاز الحقيقية من أندرويد (من غير مكتبات): إصدار النظام،
/// الرام، وهل الجهاز بيدعم كودكات H.264/HEVC/AAC. بتتقرا مرة عند
/// الفتح من MainActivity، ولو مش متاحة (ويندوز مثلًا) بتفضل فاضية.
class DeviceProfile {
  static DeviceProfile current = const DeviceProfile();
  final int sdkInt; // 0 = غير معروف
  final String release;
  final String model;
  final int totalMemMb;
  final bool lowRam;
  final int cores;
  final bool h264;
  final bool hevc;
  final bool aac;
  const DeviceProfile({
    this.sdkInt = 0,
    this.release = '',
    this.model = '',
    this.totalMemMb = 0,
    this.lowRam = false,
    this.cores = 0,
    this.h264 = true,
    this.hevc = false,
    this.aac = true,
  });

  /// جهاز قديم/ضعيف تلقائيًا: أندرويد 8.1 أو أقل، أو رام قليلة.
  bool get looksLegacy =>
      (sdkInt > 0 && sdkInt <= 27) ||
      lowRam ||
      (totalMemMb > 0 && totalMemMb <= 2560);

  static Future<void> load() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final raw = await _kOpenFileChannel
          .invokeMapMethod<String, dynamic>('getDeviceInfo')
          .timeout(const Duration(milliseconds: 1200));
      if (raw == null) return;
      int asInt(Object? v) => v is num ? v.toInt() : 0;
      current = DeviceProfile(
        sdkInt: asInt(raw['sdkInt']),
        release: (raw['release'] ?? '').toString(),
        model: (raw['model'] ?? '').toString(),
        totalMemMb: asInt(raw['totalMemMb']),
        lowRam: raw['lowRam'] == true,
        cores: asInt(raw['cores']),
        h264: raw['h264'] != false,
        hevc: raw['hevc'] == true,
        aac: raw['aac'] != false,
      );
    } catch (_) {
      // من غير بيانات جهاز البرنامج بيشتغل بالإعدادات العادية.
    }
  }
}

/// وضع الأجهزة القديمة الشغال فعلًا بعد اختيار المستخدم (تلقائي/شغال/مقفول).
bool get legacyDeviceActive {
  final mode = AppSettings.instance.legacyMode;
  if (mode == 'on') return true;
  if (mode == 'off') return false;
  return DeviceProfile.current.looksLegacy;
}

/// كاش الصور: على الجهاز الضعيف أصغر بكتير عشان الذاكرة ما تتمليش.
void applyLegacyImageCache({bool clear = false}) {
  final cache = PaintingBinding.instance.imageCache;
  if (legacyDeviceActive) {
    cache.maximumSize = 110;
    cache.maximumSizeBytes = 14 << 20;
  } else {
    cache.maximumSize = 320;
    cache.maximumSizeBytes = 48 << 20;
  }
  if (clear) {
    cache.clear();
    cache.clearLiveImages();
  }
}

/// عرض فك ترميز الصور: أصغر على الأجهزة الضعيفة (ذاكرة ومعالج أقل).
int legacyCacheWidth(int normal) =>
    legacyDeviceActive ? (normal * 2 ~/ 3).clamp(48, normal) : normal;

/// مهلة بدء التشغيل حسب إعداد البفر: مشغل أندرويد الأساسي ما بيفتحش
/// حجم البفر نفسه، فالتحكم الحقيقي عندنا هو صبر البدء والتعليق قبل
/// إعادة المحاولة — صغير = فشل سريع وتبديل أسرع، كبير = صبر أطول
/// على النت الضعيف والأجهزة القديمة وملفات MP4 التدريجية.
int startTimeoutSeconds({required bool live, required bool first}) {
  final mode = AppSettings.instance.bufferMode;
  // مهلات قصيرة: القناة اللي ما بدأتش بسرعة غالبًا صيغتها/سيرفرها
  // بطيء، فنجرب البديلة على طول بدل الانتظار الطويل قدام شاشة سودا.
  if (!first) return mode == 'large' ? 10 : 6;
  if (mode == 'small') return live ? 5 : 15;
  if (mode == 'large') return live ? 15 : 45;
  if (live) return legacyDeviceActive ? 9 : 6;
  return legacyDeviceActive ? 35 : 25;
}

/// ثواني التعليق (Buffering) قبل إعادة الاتصال التلقائية.
int stallSeconds() {
  final mode = AppSettings.instance.bufferMode;
  if (mode == 'small') return 7;
  if (mode == 'large') return 20;
  return legacyDeviceActive ? 14 : 10;
}


// ---------- مؤشر إشارة القنوات 📶 ----------
// زي شرطات شبكة الهاتف، بتصنيف صادق: أخضر كامل للسريعة فعلًا بس،
// أصفر للمتوسطة، أحمر للبطيئة أو المش شغالة، رمادي لسه ما اتفحصتش.
// الفحص خفيف: HEAD الأول، ولو السيرفر رفضه طلب صغير بأول بايتات
// ويتقفل فورًا، وبعدد متوازي محدود، وللظاهر على الشاشة بس، فمش
// بيحجز خطوط بث عند مقدم الاشتراك. مهم: اللون بيتحسب من الزمن الكلي
// المكتوب جنب الشرطات نفسه، مش من آخر محاولة لوحدها — قبل كده قناة
// مكتوب 5117ms كانت بتظهر خضرا كاملة لأن المحاولة التانية لوحدها
// كانت سريعة بعد ما الأولى علّقت.
const int kSignalUnknown = 0;
const int kSignalFast = 1;
const int kSignalMedium = 2;
const int kSignalSlow = 3;
const int kSignalDead = 4;

/// تصنيف نتيجة الفحص من كود الرد وزمن الاستجابة الكلي (منطق نقي).
/// الأخضر الكامل لحد 800ms بس، الأصفر لحد 2.5 ثانية، وبعدها أحمر.
int signalStatusFor({required int statusCode, required int ms}) {
  final ok = (statusCode >= 200 && statusCode < 400) || statusCode == 416;
  if (!ok) return kSignalDead;
  if (ms <= 800) return kSignalFast;
  if (ms <= 2500) return kSignalMedium;
  return kSignalSlow;
}

/// تصنيف التشغيل الفعلي من زمن أول صورة. التشغيل أتقل من فحص
/// الاستجابة (اتصال + تحميل أول مقطع + فك تشفير)، فحدوده أوسع،
/// بس برضه صادقة: بداية فوق 6 ثواني إشارتها حمرا.
int signalStatusForPlayback(int ms) {
  if (ms <= 2500) return kSignalFast;
  if (ms <= 6000) return kSignalMedium;
  return kSignalSlow;
}

/// ترتيب الحالة للفرز: الأسرع الأول والمش شغالة آخر حاجة.
int signalRank(int status) => switch (status) {
      kSignalFast => 0,
      kSignalMedium => 1,
      kSignalSlow => 2,
      kSignalUnknown => 3,
      _ => 4,
    };

class ChannelSignal {
  final int status;
  final int ms;
  final DateTime at;
  const ChannelSignal(this.status, this.ms, this.at);
}

class SignalChecker {
  static final SignalChecker instance = SignalChecker._();
  SignalChecker._();
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  final Map<String, ChannelSignal> _cache = <String, ChannelSignal>{};
  final List<(String, Map<String, String>)> _queue =
      <(String, Map<String, String>)>[];
  final Set<String> _queued = <String>{};
  final Set<String> _active = <String>{};

  int get pendingCount => _queue.length + _active.length;
  int get _maxParallel => legacyDeviceActive ? 2 : 3;

  ChannelSignal? info(String url) => _cache[url];
  bool isChecking(String url) => _queued.contains(url) || _active.contains(url);

  bool _fresh(ChannelSignal info) {
    final age = DateTime.now().difference(info.at);
    return info.status == kSignalDead
        ? age < const Duration(minutes: 3)
        : age < const Duration(minutes: 10);
  }

  void schedule(String url, Map<String, String> headers,
      {bool force = false}) {
    if (!AppSettings.instance.signalCheck && !force) return;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return;
    }
    final cached = _cache[url];
    if (!force && cached != null && _fresh(cached)) return;
    if (_queued.contains(url) || _active.contains(url)) return;
    _queue.add((url, headers));
    _queued.add(url);
    _pump();
  }

  /// فحص الكل (اختياري من الإعدادات): بيتحط في نفس الطابور المحدود
  /// التوازي، فمهما كبرت القائمة الضغط على السيرفر ثابت ومحدود.
  int checkAll(Iterable<(String, Map<String, String>)> targets) {
    var queued = 0;
    for (final t in targets) {
      final before = _queue.length;
      schedule(t.$1, t.$2, force: true);
      if (_queue.length > before) queued++;
    }
    revision.value++;
    return queued;
  }

  void clear() {
    _cache.clear();
    _queue.clear();
    _queued.clear();
    revision.value++;
  }

  /// نتيجة تشغيل حقيقية من المشغل: أدق من أي فحص.
  void mark(String url, int status, int ms) {
    if (url.isEmpty) return;
    _cache[url] = ChannelSignal(status, ms, DateTime.now());
    revision.value++;
  }

  void _pump() {
    while (_active.length < _maxParallel && _queue.isNotEmpty) {
      final (url, headers) = _queue.removeAt(0);
      _queued.remove(url);
      _active.add(url);
      unawaited(_probe(url, headers).whenComplete(() {
        _active.remove(url);
        revision.value++;
        _pump();
      }));
    }
  }

  Future<void> _probe(String url, Map<String, String> headers) async {
    final sw = Stopwatch()..start();
    // HEAD الأول: ما بيفتحش بث ولا يحجز خط عند مقدم الاشتراك.
    var ok = await _probeOnce(url, headers, head: true);
    if (!ok) {
      // سيرفرات كتير بترفض HEAD والبث شغال، فطلب صغير بأول
      // بايتات ويتقفل فورًا أول ما يوصل رد.
      ok = await _probeOnce(url, headers, head: false);
    }
    sw.stop();
    // اللون من الزمن الكلي اللي هيتكتب جنب الشرطات، عشان ما يحصلش
    // تاني إن قناة مكتوب عليها 5117ms وإشارتها خضرا كاملة.
    final status =
        signalStatusFor(statusCode: ok ? 200 : 0, ms: sw.elapsedMilliseconds);
    _cache[url] = ChannelSignal(status, sw.elapsedMilliseconds, DateTime.now());
  }

  Future<bool> _probeOnce(String url, Map<String, String> headers,
      {required bool head}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4);
    try {
      final uri = Uri.parse(url);
      final req = head ? await client.headUrl(uri) : await client.getUrl(uri);
      req.followRedirects = true;
      req.maxRedirects = 5;
      req.headers.set(HttpHeaders.userAgentHeader,
          _kStreamHeaders['User-Agent']!);
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (!head) req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1023');
      headers.forEach((k, v) {
        try {
          req.headers.set(k, v);
        } catch (_) {}
      });
      final resp = await req.close().timeout(const Duration(seconds: 5));
      final code = resp.statusCode;
      if (!head && code >= 200 && code < 400) {
        // أول بايتات بس وبعدين نقفل: إثبات إن البث بيرد فعلًا
        // من غير ما نفضل ماسكين خط البث.
        try {
          await resp.first.timeout(const Duration(seconds: 3));
        } catch (_) {}
      } else {
        unawaited(resp.drain<void>().catchError((_) {}));
      }
      return (code >= 200 && code < 400) || code == 416;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}

/// شرطات إشارة بروفيشنال: ٤ شرطات ملونة + زمن الاستجابة مكتوب.
class SignalBars extends StatefulWidget {
  final String url;
  final Map<String, String> headers;
  final bool compact;
  const SignalBars({
    super.key,
    required this.url,
    this.headers = const <String, String>{},
    this.compact = false,
  });
  @override
  State<SignalBars> createState() => _SignalBarsState();
}

class _SignalBarsState extends State<SignalBars> {
  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(SignalBars old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _schedule();
  }

  void _schedule() {
    // الظاهر على الشاشة بس هو اللي بيتبني، فالفحص على قد الظاهر.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) SignalChecker.instance.schedule(widget.url, widget.headers);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.url.isEmpty || !AppSettings.instance.signalCheck) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<int>(
      valueListenable: SignalChecker.revision,
      builder: (context, _, __) {
        final info = SignalChecker.instance.info(widget.url);
        final status = info?.status ?? kSignalUnknown;
        final checking = SignalChecker.instance.isChecking(widget.url);
        final (color, filled, label) = switch (status) {
          kSignalFast => (
              const Color(0xFF22C55E),
              4,
              'سريعة • ${info!.ms}ms'
            ),
          kSignalMedium => (
              const Color(0xFFF59E0B),
              2,
              'متوسطة • ${(info!.ms / 1000).toStringAsFixed(1)}ث'
            ),
          kSignalSlow => (
              const Color(0xFFEF4444),
              1,
              'بطيئة • ${(info!.ms / 1000).toStringAsFixed(1)}ث'
            ),
          kSignalDead => (const Color(0xFFEF4444), 1, 'مش شغالة'),
          _ => (
              Colors.white38,
              0,
              checking ? 'بيفحص…' : 'لسه ما اتفحصتش'
            ),
        };
        return Semantics(
          label: 'حالة القناة: $label',
          child: Tooltip(
            message: 'حالة القناة: $label',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: color.withValues(alpha: 0.65)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < 4; i++) ...[
                    Container(
                      width: 3.5,
                      height: 5.0 + i * 3,
                      decoration: BoxDecoration(
                        color: i < filled
                            ? color
                            : Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(1.5),
                      ),
                    ),
                    if (i < 3) const SizedBox(width: 2),
                  ],
                  const SizedBox(width: 6),
                  Text(
                    widget.compact && status == kSignalFast
                        ? '${info!.ms}ms'
                        : label,
                    style: TextStyle(
                      color: color,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// عدد أعمدة الشبكة بعد إعداد حجم الكروت.
int gridColumns(int base) =>
    (base + AppSettings.instance.gridDelta).clamp(2, 12);

/// محتوى أي نافذة سفلية: مرفوع فوق شريط تنقل التليفون والكيبورد
/// دايمًا، عشان الأزرار تحت ما تتقصش.
Widget sheetSafe(BuildContext context, Widget child) {
  final mq = MediaQuery.of(context);
  return SafeArea(
    top: false,
    minimum: const EdgeInsets.only(bottom: 18),
    child: Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: child,
    ),
  );
}

/// ألوان الستايل الجديد: أسود فخم ودهبي، واللوجو هو نجم الشاشة.
const Color kGold = Color(0xFFD4AF37);
const Color kGoldLight = Color(0xFFF3D27A);
const Color kLuxBg = Color(0xFF070604);
const Color kLuxSurface = Color(0xFF17130C);
const Color kLuxBorder = Color(0xFF3A2E14);

/// مقاسات الشاشة: موبايل / تابلت / ويندوز / شاشة أندرويد كبيرة وTV بوكس.
/// كل الأعمدة والمسافات والخطوط بتتدرج من هنا عشان مفيش عنصر
/// يتقص أو يتزنق في أي مقاس.
class _Screen {
  final double width;
  final double height;
  const _Screen(this.width, this.height);
  factory _Screen.of(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return _Screen(size.width, size.height);
  }
  bool get isPhone => width < 600;
  bool get isTablet => width >= 600 && width < 1024;
  bool get isLarge => width >= 1024; // ويندوز وشاشات أندرويد الكبيرة
  bool get isTvLike => width >= 1280 || AppSettings.instance.tvMode;
  double get pad => isPhone ? 14 : (isTablet ? 22 : 36);
  double get logoSize => isPhone ? 96 : (isTablet ? 124 : 152);
  double get titleSize => isPhone ? 27 : (isTablet ? 34 : 42);
  double get cardMaxWidth {
    final base = isPhone ? 205.0 : (isTablet ? 220.0 : 240.0);
    // إعداد حجم الكروت: -1 أكبر، 1 أصغر.
    return base * (1 - AppSettings.instance.gridDelta * 0.16);
  }
}

/// هيدر اللوجو البارز: اللوجو الحقيقي كبير في النص على خلفية سوداء
/// بتوهج دهبي، وتحته اسم البرنامج. شكله ما بيتغيرش، بس بيبرز.
class _LuxuryHeader extends StatelessWidget {
  final String subtitle;
  final List<Widget> actions;
  const _LuxuryHeader({required this.subtitle, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final screen = _Screen.of(context);
    final logo = screen.logoSize;
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -0.55),
          radius: 1.15,
          colors: [Color(0xFF2A2110), kLuxBg],
          stops: [0.0, 0.72],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              screen.pad, 8, screen.pad, screen.isPhone ? 14 : 20),
          child: Column(
            children: [
              if (actions.isNotEmpty)
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: actions,
                ),
              Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: kGold.withValues(alpha: 0.34),
                      blurRadius: 42,
                      spreadRadius: 2,
                    ),
                  ],
                  border: Border.all(color: kGold, width: 1.6),
                ),
                child: ClipOval(
                  child: Image.asset(
                    'assets/logo.png',
                    width: logo,
                    height: logo,
                    fit: BoxFit.cover,
                    cacheWidth: legacyCacheWidth(384),
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, __, ___) => SizedBox(
                      width: logo,
                      height: logo,
                      child: const Icon(Icons.live_tv,
                          color: kGold, size: 52),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'SMAKOVIC TV',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: screen.titleSize,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2.2,
                  color: kGoldLight,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: screen.isPhone ? 13 : 15,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// إطار تركيز ريموت واضح حوالين أي كارت (شاشات كبيرة وTV بوكس).
class _FocusRing extends StatefulWidget {
  final Widget child;
  final double radius;
  const _FocusRing({required this.child, this.radius = 18});
  @override
  State<_FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<_FocusRing> {
  bool _focused = false;
  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      onShowFocusHighlight: (v) {
        if (mounted && v != _focused) setState(() => _focused = v);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          border: Border.all(
            color: _focused ? kGold : Colors.transparent,
            width: _focused ? 2.6 : 0,
          ),
          boxShadow: _focused
              ? [
                  BoxShadow(
                    color: kGold.withValues(alpha: 0.35),
                    blurRadius: 16,
                  ),
                ]
              : const [],
        ),
        child: widget.child,
      ),
    );
  }
}

/// علامة مائية خفيفة بلوجو Smakovic TV: فوق البث في ركن المشغل
/// وفي خلفية الشاشات الرئيسية، من غير ما تغطي أزرار أو تستقبل لمس.
class _LogoWatermark extends StatelessWidget {
  final double size;
  final double opacity;
  const _LogoWatermark({required this.size, required this.opacity});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppSettings.revision,
      builder: (context, _, __) {
        final set = AppSettings.instance;
        if (!set.watermarkOn) return const SizedBox.shrink();
        final scaled = size * set.watermarkScale;
        // شفافية المشغل من الإعدادات، وخلفية الشاشات نسبة منها.
        final effective = opacity >= 0.3
            ? set.watermarkOpacity
            : opacity * (set.watermarkOpacity / 0.38);
        return IgnorePointer(
          child: Opacity(
            opacity: effective.clamp(0.0, 0.95),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(scaled * 0.22),
              child: Image.asset(
                'assets/logo.png',
                width: scaled,
                height: scaled,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    SizedBox(width: scaled, height: scaled),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// خلفية الشاشات الرئيسية: اللوجو كبير وشفاف جدًا ورا المحتوى.
class _WatermarkBackground extends StatelessWidget {
  final Widget child;
  const _WatermarkBackground({required this.child});

  @override
  Widget build(BuildContext context) {
    final shortest = MediaQuery.of(context).size.shortestSide;
    final size = (shortest * 0.72).clamp(220.0, 520.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: Center(
            child: _LogoWatermark(size: size, opacity: 0.055),
          ),
        ),
        child,
      ],
    );
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.instance.load();
  // بيانات الجهاز (أندرويد قديم؟ رام قليلة؟ كودكات؟) عشان وضع
  // الأجهزة الضعيفة يتفعّل لوحده من أول فتح.
  await DeviceProfile.load();
  // كاش صور محدود: لوجوهات وبوسترات صغيرة تتكرر من غير ما تاكل
  // الذاكرة، وأصغر بكتير على الأجهزة القديمة/الضعيفة.
  applyLegacyImageCache();
  // ويندوز: video_player الرسمي مالوش تنفيذ ويندوز، فبنفعّل محرك fvp
  // (FFmpeg) على ويندوز بس عشان HLS/TS/MKV يشتغلوا. أندرويد يفضل
  // على المشغل الرسمي زي ما هو من غير أي تغيير.
  if (!kIsWeb && Platform.isWindows) {
    try {
      fvp.registerWith(options: {
        'platforms': ['windows'],
        'video.decoders': ['D3D11', 'NVDEC', 'FFmpeg'],
      });
    } catch (_) {}
  }
  runApp(const SmakovicTvApp());
}

class Channel {
  final String name;
  final String category;
  final String freq; // تردد نايل سات (للقنوات الأصلية)
  final String? stream; // بث رسمي مجاني مباشر إن وجد
  final String? logo; // شعار من قائمة المستخدم (tvg-logo)
  final bool isUser; // من قائمة M3U الشخصية بتاعة المستخدم
  final String kind; // live | movie | series (تصنيف محتوى M3U)
  final String tvgId; // معرف دليل البرامج EPG من قائمة M3U
  final Map<String, String> headers; // هيدرز خاصة بالقناة (EXTVLCOPT)
  const Channel(this.name, this.category, this.freq,
      [this.stream,
      this.logo,
      this.isUser = false,
      this.kind = 'live',
      this.tvgId = '',
      this.headers = const <String, String>{}]);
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
const String _kUserM3uEpgKey = 'user_m3u_epg_url';
const String _kUserM3uUrlKey = 'user_m3u_source_url';

/// تصنيف محتوى M3U: قناة مباشرة ولا فيلم ولا مسلسل، من القسم
/// والرابط والامتداد، عشان يظهر في شاشته زي محتوى Xtream بالظبط.
String m3uKind(String group, String name, String url) {
  final g = group.toLowerCase();
  final u = url.toLowerCase();
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? u;
  final seriesGroup = g.contains('series') ||
      g.contains('مسلسل') ||
      g.contains('حلقات') ||
      g.contains('season');
  final movieGroup = g.contains('movie') ||
      g.contains('film') ||
      g.contains('vod') ||
      g.contains('أفلام') ||
      g.contains('افلام') ||
      g.contains('سينما');
  if (path.contains('/series/') ||
      RegExp(r'\bs\d{1,2}\s*e\d{1,3}\b', caseSensitive: false)
          .hasMatch(name) ||
      (seriesGroup && !path.contains('/live/'))) {
    return 'series';
  }
  final vodExt = RegExp(r'\.(mp4|mkv|avi|mov|webm|wmv|m4v)(\?|$)')
      .hasMatch(u);
  if (path.contains('/movie/') ||
      path.contains('/vod/') ||
      (movieGroup && !path.contains('/live/')) ||
      (vodExt && !path.contains('/live/'))) {
    return 'movie';
  }
  return 'live';
}

/// اسم من الرابط نفسه لما القناة مالهاش اسم في الملف.
String _nameFromUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return 'قناة بدون اسم';
  final segs = uri.pathSegments.where((e) => e.isNotEmpty).toList();
  for (final seg in segs.reversed) {
    var t = Uri.decodeComponent(seg);
    t = t.replaceAll(
        RegExp(r'\.(m3u8|ts|mp4|mkv|avi|mov|mpd)$', caseSensitive: false),
        '');
    t = t.replaceAll(RegExp(r'[_-]+'), ' ').trim();
    if (t.isNotEmpty && int.tryParse(t) == null && t.length > 1) return t;
  }
  return uri.host.isEmpty ? 'قناة بدون اسم' : uri.host;
}

class M3uParsed {
  final List<Channel> channels;
  final String epgUrl;
  const M3uParsed(this.channels, this.epgUrl);
}

/// Parser تدريجي لملف M3U بتاع المستخدم نفسه، سطر بسطر، من غير
/// تحميل النص كله في الذاكرة ومن غير أي حد لعدد القنوات:
/// #EXTINF بخصائص بعلامات تنصيص أو من غير، tvg-id/tvg-name/tvg-logo/
/// group-title، #EXTGRP، #EXTVLCOPT (User-Agent/Referer)، #EXTHTTP،
/// روابط بهيدرز بعد علامة |، روابط من غير اسم (الاسم من الرابط)،
/// ورابط دليل البرامج x-tvg-url من سطر #EXTM3U. الترتيب الأصلي
/// بيتحفظ زي ما هو في الملف، والأقسام من group-title/#EXTGRP.
/// لو [retainChannels] مقفولة القنوات بتتبعت لـ[onChannel] بس
/// (للحفظ التدريجي في ملف) ومش بتتخزن في الذاكرة.
class M3uStreamParser {
  M3uStreamParser({
    this.baseUrl = '',
    this.onChannel,
    this.retainChannels = true,
  });

  final String baseUrl;
  final void Function(Channel channel)? onChannel;
  final bool retainChannels;
  final List<Channel> channels = <Channel>[];
  final Set<int> _seen = <int>{};
  String epgUrl = '';
  int count = 0;
  bool sawExtInf = false;
  bool sawHlsMarker = false;

  String? _pendingName;
  String? _pendingGroup;
  String? _currentGroup;
  String? _pendingLogo;
  String _pendingTvgId = '';
  Map<String, String> _pendingHeaders = <String, String>{};

  static final RegExp _attrRe = RegExp(
      r'''([A-Za-z0-9_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s,]+))''');

  void _resetPending() {
    _pendingName = null;
    _pendingGroup = null;
    _pendingLogo = null;
    _pendingTvgId = '';
    _pendingHeaders = <String, String>{};
  }

  static int _hash(String v) {
    // FNV-1a: مفتاح منع تكرار خفيف بدل تخزين كل رابط كنص.
    var h = 0x811c9dc5;
    for (final c in v.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0x7fffffffffffffff;
    }
    return h;
  }

  void addLine(String rawLine) {
    final line = rawLine.replaceAll('\uFEFF', '').trim();
    if (line.isEmpty) return;
    if (line.startsWith('#EXTM3U')) {
      for (final m in _attrRe.allMatches(line)) {
        final k = m.group(1)!.toLowerCase();
        final v = (m.group(2) ?? m.group(3) ?? m.group(4) ?? '').trim();
        if ((k == 'x-tvg-url' || k == 'url-tvg' || k == 'tvg-url') &&
            v.isNotEmpty) {
          epgUrl = v.split(',').first.trim();
        }
      }
      return;
    }
    if (line.startsWith('#EXT-X-')) {
      sawHlsMarker = true;
      return;
    }
    if (line.startsWith('#EXTINF')) {
      sawExtInf = true;
      final attrs = <String, String>{};
      for (final m in _attrRe.allMatches(line)) {
        attrs[m.group(1)!.toLowerCase()] =
            (m.group(2) ?? m.group(3) ?? m.group(4) ?? '').trim();
      }
      var displayName = '';
      var inQuotes = false;
      var inSingle = false;
      for (var i = 0; i < line.length; i++) {
        final ch = line[i];
        if (ch == '"' && !inSingle) inQuotes = !inQuotes;
        if (ch == "'" && !inQuotes) inSingle = !inSingle;
        if (ch == ',' && !inQuotes && !inSingle) {
          displayName = line.substring(i + 1).trim();
          break;
        }
      }
      _pendingName = displayName.isNotEmpty
          ? displayName
          : (attrs['tvg-name'] ?? attrs['name'] ?? '').trim();
      _pendingGroup = (attrs['group-title'] ?? attrs['group'] ?? '').trim();
      if (_pendingGroup!.isEmpty) _pendingGroup = _currentGroup;
      _pendingTvgId = (attrs['tvg-id'] ?? attrs['tvg_id'] ?? '').trim();
      final logo = (attrs['tvg-logo'] ?? attrs['logo'] ?? '').trim();
      final logoUri = Uri.tryParse(logo);
      _pendingLogo = (logoUri != null &&
              (logoUri.scheme == 'http' || logoUri.scheme == 'https') &&
              logoUri.host.isNotEmpty)
          ? logo
          : null;
      return;
    }
    if (line.startsWith('#EXTGRP:')) {
      _currentGroup = line.substring('#EXTGRP:'.length).trim();
      if (_pendingName != null) _pendingGroup = _currentGroup;
      return;
    }
    if (line.startsWith('#EXTVLCOPT:')) {
      final opt = line.substring('#EXTVLCOPT:'.length).trim();
      final eq = opt.indexOf('=');
      if (eq > 0) {
        final k = opt.substring(0, eq).trim().toLowerCase();
        final v = opt.substring(eq + 1).trim();
        if (k == 'http-user-agent' && v.isNotEmpty) {
          _pendingHeaders['User-Agent'] = v;
        } else if ((k == 'http-referrer' || k == 'http-referer') &&
            v.isNotEmpty) {
          _pendingHeaders['Referer'] = v;
        }
      }
      return;
    }
    if (line.startsWith('#EXTHTTP:')) {
      try {
        final decoded = jsonDecode(line.substring('#EXTHTTP:'.length).trim());
        if (decoded is Map) {
          decoded.forEach((k, v) {
            final key = k.toString().trim();
            final val = v.toString().trim();
            if (key.isNotEmpty && val.isNotEmpty) {
              _pendingHeaders[key] = val;
            }
          });
        }
      } catch (_) {}
      return;
    }
    if (line.startsWith('#')) return;
    // رابط بهيدرز بعد علامة | زي: url|User-Agent=X&Referer=Y
    var url = line;
    final headers = Map<String, String>.from(_pendingHeaders);
    final pipe = line.indexOf('|');
    if (pipe > 0) {
      url = line.substring(0, pipe).trim();
      for (final part in line.substring(pipe + 1).split('&')) {
        final eq = part.indexOf('=');
        if (eq > 0) {
          headers[Uri.decodeComponent(part.substring(0, eq)).trim()] =
              Uri.decodeComponent(part.substring(eq + 1)).trim();
        }
      }
    }
    // روابط نسبية أو //host/path بتتحل على رابط القائمة نفسه.
    var resolved = url.replaceAll(' ', '%20');
    if (resolved.startsWith('//')) {
      final baseScheme = Uri.tryParse(baseUrl)?.scheme ?? 'http';
      resolved = '$baseScheme:$resolved';
    } else if (!resolved.contains('://') && baseUrl.isNotEmpty) {
      try {
        resolved = Uri.parse(baseUrl).resolve(resolved).toString();
      } catch (_) {}
    }
    url = resolved;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.scheme == 'http' ||
            uri.scheme == 'https' ||
            uri.scheme == 'rtsp' ||
            uri.scheme == 'rtmp') ||
        uri.host.isEmpty) {
      _resetPending();
      return;
    }
    final name = (_pendingName == null || _pendingName!.isEmpty)
        ? _nameFromUrl(url)
        : _pendingName!;
    final group = (_pendingGroup == null || _pendingGroup!.isEmpty)
        ? (_currentGroup == null || _currentGroup!.isEmpty
            ? 'قائمتي'
            : _currentGroup!)
        : _pendingGroup!;
    if (_seen.add(_hash('$url|$_pendingName'))) {
      final channel = Channel(name, group, 'من قائمتك', url, _pendingLogo,
          true, m3uKind(group, name, url), _pendingTvgId, headers);
      count++;
      if (retainChannels) channels.add(channel);
      onChannel?.call(channel);
    }
    _resetPending();
  }
}

M3uParsed parseM3uFull(String text, {String baseUrl = ''}) {
  final parser = M3uStreamParser(baseUrl: baseUrl);
  for (final line in const LineSplitter().convert(text)) {
    parser.addLine(line);
  }
  return M3uParsed(parser.channels, parser.epgUrl);
}

List<Channel> parseM3u(String text) => parseM3uFull(text).channels;

/// هل المحتوى ده بث HLS مباشر (.m3u8 قناة واحدة) ولا قائمة M3U؟
/// البث المباشر فيه #EXT-X-STREAM-INF/#EXT-X-TARGETDURATION ومفيهوش
/// #EXTINF، والقائمة العكس. التمييز بالمحتوى مش بالامتداد، لأن
/// رابط .m3u8 ممكن يرجّع قائمة قنوات كاملة والعكس.
bool isHlsStreamText(String text) {
  final t = text.toUpperCase();
  // قائمة قنوات حقيقية فيها #EXTINF:-1 بخصائص/أقسام. بث HLS
  // المباشر (media playlist) فيه #EXTINF:10.0 للمقاطع، فما ينفعش
  // وجود #EXTINF لوحده ينفي إنه بث مباشر.
  if (t.contains('#EXTINF:-1') || t.contains('GROUP-TITLE')) return false;
  return t.contains('#EXT-X-STREAM-INF') ||
      t.contains('#EXT-X-TARGETDURATION') ||
      t.contains('#EXT-X-MEDIA-SEQUENCE') ||
      t.contains('#EXT-X-VERSION');
}

/// تحويل رابط بث M3U8 مباشر لقائمة من قناة واحدة، عشان يتحفظ باسم
/// ضمن القوائم المتعددة ويشتغل في المشغل واللوحة والمفضلة زي M3U.
String singleM3u8AsM3u(String url, String name) {
  final cleanName = name.trim().isEmpty ? _nameFromUrl(url) : name.trim();
  final safeName = cleanName.replaceAll(RegExp(r'[\r\n,"]'), ' ').trim();
  return '#EXTM3U\n'
      '#EXTINF:-1 group-title="M3U8 📡",$safeName\n'
      '$url\n';
}

/// كتابة قناة واحدة بصيغة M3U نظيفة برابط مطلق.
void writeChannelM3u(StringSink b, Channel c) {
  String esc(String v) => v.replaceAll('"', "'");
  b.write('#EXTINF:-1');
  if (c.tvgId.isNotEmpty) b.write(' tvg-id="${esc(c.tvgId)}"');
  if (c.logo != null && c.logo!.isNotEmpty) {
    b.write(' tvg-logo="${esc(c.logo!)}"');
  }
  b.write(' group-title="${esc(c.category)}"');
  b.writeln(',${c.name.replaceAll(RegExp(r'[\r\n]'), ' ')}');
  c.headers.forEach((k, v) {
    if (k.toLowerCase() == 'user-agent') {
      b.writeln('#EXTVLCOPT:http-user-agent=$v');
    } else if (k.toLowerCase() == 'referer' ||
        k.toLowerCase() == 'referrer') {
      b.writeln('#EXTVLCOPT:http-referrer=$v');
    }
  });
  b.writeln(c.stream ?? '');
}

/// إعادة كتابة القنوات كقائمة M3U نظيفة بروابط مطلقة (لما القائمة
/// الأصلية فيها روابط نسبية، عشان تفضل شغالة بعد الحفظ).
String channelsToM3u(List<Channel> channels, String epgUrl) {
  final b = StringBuffer('#EXTM3U');
  if (epgUrl.isNotEmpty) b.write(' x-tvg-url="$epgUrl"');
  b.writeln();
  for (final c in channels) {
    writeChannelM3u(b, c);
  }
  return b.toString();
}

/// تقدم جلب/تحليل قائمة: بايتات وصلت وعدد قنوات اتلقى لحد دلوقتي.
typedef M3uProgressCallback = void Function(int bytes, int channels);

/// نتيجة جلب قائمة: القنوات محفوظة مضغوطة في ملف مؤقت جاهز يتنقل
/// لمكان الحفظ الدائم، من غير ما النص كله يقعد في الذاكرة.
class M3uFetchResult {
  final int count;
  final String epgUrl;
  final String source;
  final String tempPath;
  final bool isHlsStream;
  const M3uFetchResult({
    required this.count,
    required this.epgUrl,
    required this.source,
    required this.tempPath,
    this.isHlsStream = false,
  });
}

/// كاتب تدريجي: قنوات M3U بتتكتب مضغوطة (gzip) في ملف أول بأول.
class M3uTempWriter {
  M3uTempWriter._(this.file, this._fileSink, this._gzipSink);

  final File file;
  final IOSink _fileSink;
  final Sink<List<int>> _gzipSink;
  final StringBuffer _buf = StringBuffer();
  int count = 0;
  bool _closed = false;

  static Future<M3uTempWriter> create() async {
    final dir = await getTemporaryDirectory();
    final file = File(
        '${dir.path}/smakovic_m3u_${DateTime.now().microsecondsSinceEpoch}.m3u.gz');
    final fileSink = file.openWrite();
    final gzipSink = gzip.encoder.startChunkedConversion(fileSink);
    final writer = M3uTempWriter._(file, fileSink, gzipSink);
    writer._buf.writeln('#EXTM3U');
    return writer;
  }

  void _flush() {
    if (_buf.isEmpty) return;
    _gzipSink.add(utf8.encode(_buf.toString()));
    _buf.clear();
  }

  void addChannel(Channel channel) {
    count++;
    writeChannelM3u(_buf, channel);
    if (_buf.length >= 65536) _flush();
  }

  Future<String> close() async {
    if (!_closed) {
      _closed = true;
      _flush();
      // قفل gzip بيقفّل ملف الإخراج نفسه؛ flush بعده بيعلّق للأبد
      // (اتأكد باختبار محلي). بنستنى done بس.
      _gzipSink.close();
      await _fileSink.done;
    }
    return file.path;
  }

  Future<void> abort() async {
    try {
      if (!_closed) {
        _closed = true;
        _gzipSink.close();
        await _fileSink.done;
      }
    } catch (_) {}
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

/// تحليل سطور M3U تدريجيًا وحفظ القنوات مضغوطة في ملف مؤقت.
/// بيكتشف صفحة الويب ورد JSON وبث HLS المباشر من أول سطور.
Future<M3uFetchResult> parseM3uLinesToTemp(
  Stream<String> lines, {
  String baseUrl = '',
  String source = '',
  M3uProgressCallback? onProgress,
  int Function()? bytesSoFar,
  PlaylistCancelToken? cancelToken,
  Duration idleTimeout = const Duration(seconds: 60),
}) async {
  final writer = await M3uTempWriter.create();
  final parser = M3uStreamParser(
    baseUrl: baseUrl,
    retainChannels: false,
    onChannel: writer.addChannel,
  );
  var sawMeaningful = false;
  var lineNo = 0;
  try {
    // مهلة خمول: لو مفيش سطر جديد وصل في المهلة دي بنوقف برسالة
    // واضحة بدل تعليق لا نهائي. القائمة الكبيرة بتكمل طول ما
    // السطور بتوصل، فده مش حد لحجمها.
    final timedLines = lines.timeout(idleTimeout, onTimeout: (sink) {
      sink.addError(const PlaylistFetchException(
          'السيرفر وقف يبعت في نص القائمة. اتأكد من النت وجرّب تاني.'));
      sink.close();
    });
    await for (final raw in timedLines) {
      lineNo++;
      if (lineNo % 500 == 1) cancelToken?.throwIfCancelled();
      final line = raw.trim();
      // بث HLS مباشر (master/media playlist): بنتعرف عليه من أول
      // سطر #EXT-X- قبل ما يتحلل كقنوات، ونوقف القراءة فورًا
      // بدل انتظار باقي الرد أو مهلة الخمول.
      if (!parser.sawExtInf && line.toUpperCase().startsWith('#EXT-X-')) {
        await writer.abort();
        return M3uFetchResult(
          count: 0,
          epgUrl: '',
          source: source,
          tempPath: '',
          isHlsStream: true,
        );
      }
      if (line.isNotEmpty && !sawMeaningful) {
        sawMeaningful = true;
        final lower = line.toLowerCase();
        if (lower.startsWith('<!doctype html') || lower.startsWith('<html')) {
          throw const PlaylistFetchException(
              'الرابط ده بيفتح صفحة ويب مش قائمة قنوات. حط رابط القائمة نفسه (get.php أو .m3u أو .m3u8) مش رابط موقع.');
        }
        if (line.startsWith('{') || line.startsWith('[')) {
          throw const PlaylistFetchException(
              'السيرفر رد برسالة بدل القائمة، غالبًا بيانات الاشتراك غلط أو خلص. راجع اسم المستخدم وكلمة السر في الرابط.');
        }
      }
      parser.addLine(raw);
      if (lineNo % 2000 == 0) {
        onProgress?.call(bytesSoFar?.call() ?? 0, parser.count);
        // تنفيس للواجهة عشان ما تهنجش مع القوائم الضخمة.
        await Future<void>.delayed(Duration.zero);
      }
    }
  } catch (_) {
    await writer.abort();
    rethrow;
  }
  if (!sawMeaningful) {
    await writer.abort();
    throw const PlaylistFetchException(
        'السيرفر رد بقائمة فاضية. اتأكد إن الاشتراك شغال وإن الرابط فيه بياناتك صح.');
  }
  if (parser.count == 0) {
    await writer.abort();
    throw const PlaylistFetchException(
        'وصلنا للسيرفر بس الرد مفيهوش قنوات. اتأكد إن الرابط رابط قائمة M3U كاملة مش رابط قناة واحدة بصيغة تانية.');
  }
  onProgress?.call(bytesSoFar?.call() ?? 0, parser.count);
  final path = await writer.close();
  return M3uFetchResult(
    count: parser.count,
    epgUrl: parser.epgUrl,
    source: source,
    tempPath: path,
  );
}

/// حفظ قنوات جاهزة (لصق) مضغوطة في ملف مؤقت، تدريجيًا.
Future<M3uFetchResult> writeChannelsToTemp(
  List<Channel> channels, {
  String epgUrl = '',
  String source = '',
  M3uProgressCallback? onProgress,
}) async {
  final writer = await M3uTempWriter.create();
  try {
    for (var i = 0; i < channels.length; i++) {
      writer.addChannel(channels[i]);
      if (i % 5000 == 4999) {
        onProgress?.call(0, i + 1);
        await Future<void>.delayed(Duration.zero);
      }
    }
    onProgress?.call(0, channels.length);
    final path = await writer.close();
    return M3uFetchResult(
      count: channels.length,
      epgUrl: epgUrl,
      source: source,
      tempPath: path,
    );
  } catch (_) {
    await writer.abort();
    rethrow;
  }
}

/// تنظيف رابط القائمة اللي المستخدم لصقه: مسافات، علامات تنصيص،
/// &amp; من النسخ من صفحات، ولو مفيش scheme بنضيف http://.
String normalizePlaylistUrl(String raw) {
  var t = raw.trim().split(RegExp(r'\s+')).first.trim();
  t = t.replaceAll('&amp;', '&').replaceAll('&#38;', '&');
  while (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith("'") && t.endsWith("'")))) {
    t = t.substring(1, t.length - 1).trim();
  }
  if (t.isNotEmpty && !t.contains('://')) t = 'http://$t';
  return t.replaceAll(' ', '%20');
}

/// روابط المحاولة: الرابط زي ما هو الأول، ولو get.php ناقص
/// type/output بنجرّب type=m3u_plus&output=ts (الصيغة اللي
/// سيرفرات Xtream بتطلّع بيها قائمة M3U كاملة).
List<Uri> playlistUrlCandidates(Uri uri) {
  final out = <Uri>[uri];
  final isGetPhp = uri.path.toLowerCase().endsWith('get.php');
  if (isGetPhp) {
    final q = Map<String, String>.from(uri.queryParameters);
    var changed = false;
    if ((q['type'] ?? '').isEmpty) {
      q['type'] = 'm3u_plus';
      changed = true;
    }
    if ((q['output'] ?? '').isEmpty) {
      q['output'] = 'ts';
      changed = true;
    }
    if (changed) out.add(uri.replace(queryParameters: q));
  }
  return out;
}

/// إلغاء استيراد قائمة: زرار الإلغاء في شاشة الاستيراد بيقفّل
/// الاتصال فورًا بدل ما المستخدم يستنى مهلة أو تعليق.
class PlaylistCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = <void Function()>[];
  bool get isCancelled => _cancelled;
  void onCancel(void Function() f) {
    if (_cancelled) {
      f();
    } else {
      _listeners.add(f);
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final f in List<void Function()>.from(_listeners)) {
      try {
        f();
      } catch (_) {}
    }
    _listeners.clear();
  }

  void throwIfCancelled() {
    if (_cancelled) {
      throw const PlaylistFetchException(
          'اتلغى الاستيراد. القائمة اللي كانت محفوظة زي ما هي ما اتغيرتش.');
    }
  }
}

class PlaylistFetchException implements Exception {
  final String message;
  const PlaylistFetchException(this.message);
  @override
  String toString() => message;
}

String _httpStatusArabic(int code) {
  if (code == 401 || code == 403) {
    return 'السيرفر رفض الرابط (HTTP $code). غالبًا اسم المستخدم أو كلمة السر غلط أو الاشتراك خلص. راجع بيانات اشتراكك في الرابط.';
  }
  if (code == 404) {
    return 'الرابط مش موجود على السيرفر (HTTP 404). اتأكد إنك ناسخ رابط القائمة كامل وصح.';
  }
  if (code >= 500) {
    return 'السيرفر نفسه فيه مشكلة دلوقتي (HTTP $code). جرّب تاني بعد شوية.';
  }
  return 'السيرفر رد بـ HTTP $code بدل القائمة. اتأكد إن الرابط رابط قائمة M3U/M3U8 صح.';
}

/// فك gzip لو المحتوى مضغوط من غير هيدر (بيتعرف من أول بايتين)،
/// مع عدّ البايتات للتقدم. كله Streaming من غير حد لحجم القائمة.
Stream<List<int>> _maybeGunzip(
    Stream<List<int>> input, void Function(int total) onBytes) {
  // Controller صريح بدل async* + StreamIterator: إلغاء الاشتراك
  // (زي لما نكتشف بث HLS مباشر من أول سطر) بيقفّل مصدر الشبكة
  // فورًا، ومش بيستنى البايت الجاي من سيرفر ممكن يفضل فاتح
  // الاتصال — ده كان سبب تعليق استيراد رابط M3U8 المباشر.
  late StreamController<List<int>> out;
  StreamSubscription<List<int>>? sub;
  Sink<List<int>>? decoderSink;
  var head = <int>[];
  var decided = false;
  var total = 0;

  void emit(List<int> chunk) {
    if (chunk.isEmpty) return;
    total += chunk.length;
    onBytes(total);
    if (decoderSink != null) {
      decoderSink!.add(chunk);
    } else if (!out.isClosed) {
      out.add(chunk);
    }
  }

  out = StreamController<List<int>>(
    onListen: () {
      sub = input.listen(
        (chunk) {
          if (!decided) {
            head.addAll(chunk);
            if (head.length < 2) return;
            decided = true;
            if (head[0] == 0x1f && head[1] == 0x8b) {
              decoderSink = gzip.decoder.startChunkedConversion(out.sink);
            }
            final first = head;
            head = <int>[];
            emit(first);
            return;
          }
          emit(chunk);
        },
        onError: (Object e, StackTrace st) {
          if (!out.isClosed) out.addError(e, st);
        },
        onDone: () {
          if (!decided) {
            decided = true;
            final rest = head;
            head = <int>[];
            emit(rest);
          }
          if (decoderSink != null) {
            decoderSink!.close();
          } else if (!out.isClosed) {
            out.close();
          }
        },
      );
    },
    onPause: () => sub?.pause(),
    onResume: () => sub?.resume(),
    onCancel: () async {
      await sub?.cancel();
    },
  );
  return out.stream;
}

/// جلب قائمة من رابط واحد Streaming: متابعة إعادة التوجيه يدويًا،
/// فك gzip، وتحليل وحفظ تدريجي في ملف مضغوط. مفيش أي حد للحجم.
Future<M3uFetchResult> _fetchPlaylistOnce(
  Uri uri, {
  bool acceptBadCert = false,
  String preferredName = '',
  M3uProgressCallback? onProgress,
  PlaylistCancelToken? cancelToken,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..autoUncompress = true;
  if (acceptBadCert) {
    // سيرفرات IPTV كتير شهادتها منتهية/غير صالحة وبرامج التشغيل
    // التانية بتعديها. بنقبلها بس للسيرفر اللي المستخدم دخّله بنفسه
    // وبعد ما المحاولة العادية فشلت بسبب الشهادة.
    client.badCertificateCallback = (cert, host, port) => host == uri.host;
  }
  // زرار الإلغاء بيقفّل الاتصال نفسه فورًا.
  cancelToken?.onCancel(() => client.close(force: true));
  try {
    cancelToken?.throwIfCancelled();
    var current = uri;
    for (var hop = 0; hop <= 6; hop++) {
      final request =
          await client.getUrl(current).timeout(const Duration(seconds: 30));
      request.followRedirects = false;
      request.headers
          .set(HttpHeaders.userAgentHeader, _kStreamHeaders['User-Agent']!);
      request.headers.set(HttpHeaders.acceptHeader, '*/*');
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip, deflate');
      request.headers.set(HttpHeaders.acceptLanguageHeader, 'ar,en;q=0.8');
      request.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
      final response =
          await request.close().timeout(const Duration(seconds: 60));
      final code = response.statusCode;
      if (code == 301 ||
          code == 302 ||
          code == 303 ||
          code == 307 ||
          code == 308) {
        final loc = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>().catchError((_) {});
        if (loc == null || loc.isEmpty || hop == 6) {
          throw const PlaylistFetchException(
              'السيرفر بيحوّل الرابط كذا مرة ومش بيوصل للقائمة. اتأكد من الرابط.');
        }
        current = current.resolve(loc);
        continue;
      }
      if (code != 200) {
        await response.drain<void>().catchError((_) {});
        throw PlaylistFetchException(_httpStatusArabic(code));
      }
      var bytes = 0;
      final charset =
          (response.headers.contentType?.charset ?? '').toLowerCase();
      final decoder = (charset.contains('8859') ||
              charset.contains('windows-125') ||
              charset.contains('latin'))
          ? latin1.decoder
          : const Utf8Decoder(allowMalformed: true);
      // مهلة خمول بس (مش مهلة إجمالية): القائمة مهما كبرت تكمل
      // طول ما البايتات بتوصل.
      final lines = _maybeGunzip(
        response.timeout(const Duration(seconds: 60)),
        (total) => bytes = total,
      ).transform(decoder).transform(const LineSplitter());
      final result = await parseM3uLinesToTemp(
        lines,
        baseUrl: current.toString(),
        onProgress: onProgress,
        bytesSoFar: () => bytes,
        cancelToken: cancelToken,
      );
      if (result.isHlsStream) {
        // بث M3U8 مباشر: قناة واحدة بنفس مميزات M3U.
        final parsed = parseM3uFull(
            singleM3u8AsM3u(current.toString(), preferredName));
        final single = await writeChannelsToTemp(parsed.channels,
            source: 'رابط M3U8 📡', onProgress: onProgress);
        return single;
      }
      final isM3u8 = current.path.toLowerCase().endsWith('.m3u8');
      return M3uFetchResult(
        count: result.count,
        epgUrl: result.epgUrl,
        source: isM3u8 ? 'رابط M3U8 📂' : 'رابط M3U 📂',
        tempPath: result.tempPath,
      );
    }
    throw const PlaylistFetchException('ما وصلناش للقائمة من الرابط ده.');
  } finally {
    client.close(force: true);
  }
}

/// جلب قائمة M3U أو بث M3U8 من رابط المستخدم Streaming ومن غير
/// أي حد للحجم أو عدد القنوات. بترجع ملف مضغوط جاهز للحفظ وعدد
/// القنوات، أو ترمي PlaylistFetchException برسالة عربية واضحة.
Future<M3uFetchResult> fetchM3uFromUrl(
  String rawUrl, {
  String preferredName = '',
  M3uProgressCallback? onProgress,
  PlaylistCancelToken? cancelToken,
}) async {
  final urlText = normalizePlaylistUrl(rawUrl);
  final uri = Uri.tryParse(urlText);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    throw const PlaylistFetchException(
        'حط رابط صح بيبدأ بـ http أو https، زي رابط get.php بتاع اشتراكك أو رابط .m3u8.');
  }
  PlaylistFetchException? lastError;
  for (final candidate in playlistUrlCandidates(uri)) {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        cancelToken?.throwIfCancelled();
        return await _fetchPlaylistOnce(
          candidate,
          acceptBadCert: attempt == 1,
          preferredName: preferredName,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
      } on HandshakeException {
        if (attempt == 0) continue; // محاولة تانية بقبول شهادة السيرفر
        lastError = const PlaylistFetchException(
            'مشكلة في شهادة أمان السيرفر (HTTPS). جرّب نفس الرابط بـ http بدل https لو اشتراكك بيدعمه.');
      } on TlsException {
        if (attempt == 0) continue;
        lastError = const PlaylistFetchException(
            'مشكلة في اتصال الأمان بالسيرفر (HTTPS). جرّب نفس الرابط بـ http بدل https لو اشتراكك بيدعمه.');
      } on PlaylistFetchException catch (e) {
        if (cancelToken?.isCancelled ?? false) rethrow;
        lastError = e;
        break; // جرّب الرابط البديل (get.php المعدّل) لو موجود
      } on SocketException {
        cancelToken?.throwIfCancelled();
        throw const PlaylistFetchException(
            'مش عارفين نوصل للسيرفر. اتأكد إن النت واصل وإن عنوان السيرفر في الرابط صح.');
      } on TimeoutException {
        cancelToken?.throwIfCancelled();
        throw const PlaylistFetchException(
            'السيرفر اتأخر أوي في الرد. اتأكد من النت وجرّب تاني، القوائم الكبيرة بتاخد وقت.');
      } on HttpException {
        cancelToken?.throwIfCancelled();
        lastError = const PlaylistFetchException(
            'الاتصال بالسيرفر اتقطع قبل ما القائمة توصل. جرّب تاني.');
        break;
      }
    }
  }
  throw lastError ??
      const PlaylistFetchException(
          'ما قدرناش نجيب القائمة من الرابط ده. اتأكد إن الرابط شغال.');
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
  'إشارة قوية 📶',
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
// قنوات عربية إضافية ببث رسمي مجاني، اتحقق من روابطها في 2026-12-27.
const String _sAjMubasher =
    'https://live-hls-apps-ajm-fa.getaj.net/AJM/index.m3u8';
const String _sFrance24 =
    'https://live.france24.com/hls/live/2037222/F24_AR_HI_HLS/master_5000.m3u8';
const String _sDwArabic =
    'https://dwamdstream103.akamaized.net/hls/live/2015526/dwstream103/master.m3u8';
const String _sTrtArabi = 'https://tv-trtarabi.medya.trt.com.tr/master.m3u8';
const String _sAlAraby =
    'https://live.kwikmotion.com/alaraby1live/alaraby_abr/playlist.m3u8';
const String _sAlAraby2 =
    'https://live.kwikmotion.com/alaraby2live/alaraby2.smil/playlist.m3u8';
const String _sCgtnArabic =
    'https://arabic-liveali.cgtn.com/hls/LSveq57bErWLinBnxosqjisZ220802LSTefTAS9zc9mpU08y3np9TH220802cd/playlist.m3u8';
const String _sArabiyaBusiness =
    'https://live.alarabiya.net/alarabiapublish/aswaaq.smil/playlist.m3u8';
const String _sEkhbariya =
    'https://cdn-globecast.akamaized.net/live/eds/al_ekhbariya/hls_roku/index.m3u8';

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
  Channel('الجزيرة مباشر', kCatNews, 'بث رسمي مجاني أونلاين', _sAjMubasher),
  Channel('فرانس 24 عربية', kCatNews, 'بث رسمي مجاني أونلاين', _sFrance24),
  Channel('DW عربية', kCatNews, 'بث رسمي مجاني أونلاين', _sDwArabic),
  Channel('TRT عربي', kCatNews, 'بث رسمي مجاني أونلاين', _sTrtArabi),
  Channel('العربي', kCatNews, 'بث رسمي مجاني أونلاين', _sAlAraby),
  Channel('العربي 2', kCatNews, 'بث رسمي مجاني أونلاين', _sAlAraby2),
  Channel('CGTN العربية', kCatNews, 'بث رسمي مجاني أونلاين', _sCgtnArabic),
  Channel('العربية Business', kCatNews, 'بث رسمي مجاني أونلاين',
      _sArabiyaBusiness),
  Channel('الإخبارية السعودية', kCatNews, 'بث رسمي مجاني أونلاين',
      _sEkhbariya),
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

/// ثيمات ألوان يختارها صاحب البرنامج من الإعدادات.
ThemeData _appTheme(String name, bool tvMode) {
  final (bg, primary, secondary, surface) = switch (name) {
    'emerald' => (const Color(0xFF04150E), const Color(0xFF10B981),
        const Color(0xFFF59E0B), const Color(0xFF0C2B1E)),
    'royal' => (const Color(0xFF12082B), const Color(0xFF8B5CF6),
        const Color(0xFF38BDF8), const Color(0xFF241447)),
    'sunset' => (const Color(0xFF1D0B12), const Color(0xFFF97316),
        const Color(0xFFEC4899), const Color(0xFF33151F)),
    'mono' => (const Color(0xFF0A0A0A), const Color(0xFFE5E7EB),
        const Color(0xFF9CA3AF), const Color(0xFF1F1F1F)),
    _ => (kLuxBg, kGold, kGoldLight, kLuxSurface),
  };
  return ThemeData.dark(useMaterial3: true).copyWith(
    scaffoldBackgroundColor: bg,
    colorScheme: ColorScheme.dark(
        primary: primary, secondary: secondary, surface: surface),
    // وضع التلفزيون: تركيز الريموت باين بوضوح حوالين العنصر المختار.
    // تركيز الريموت واضح دايمًا، وأوضح في وضع التلفزيون.
    focusColor: primary.withValues(alpha: tvMode ? 0.5 : 0.32),
    highlightColor: primary.withValues(alpha: tvMode ? 0.38 : 0.22),
  );
}


// ===== ريموت Smakovic TV (مخصوص للبرنامج بس) =====
// الشاشة الكبيرة/الويندوز/التابلت تستقبل، والموبايل يتحكم بطريقتين:
// 1) نفس الواي فاي: سيرفر محلي صغير جوه البرنامج + PIN من ٤ أرقام.
// 2) عن طريق النت من أي مكان: كود اقتران سري طويل، والأوامر بتمر
//    عبر وسيط مجاني (ntfy.sh) من غير حساب ولا تكلفة ولا سيرفر خاص.
// الريموت بيتحكم في Smakovic TV بس، مش في الجهاز ولا برامج تانية.
// اللي بيمر عبر الوسيط: الأوامر وأسماء القنوات بس، أبدًا روابط البث
// ولا بيانات الاشتراك. كود الاقتران سرّي: اللي معاه الكود يقدر
// يتحكم في البرنامج، فما يتبعتش لحد غريب.

abstract class RemoteTarget {
  Map<String, dynamic> remoteState();
  List<Map<String, dynamic>> remoteChannels(String query);
  Future<bool> remoteCommand(String cmd, Object? arg);
}

class RemoteHub {
  static final RemoteHub instance = RemoteHub._();
  RemoteHub._();

  static const int kLanPort = 47831;
  static const String kDefaultRelay = 'https://ntfy.sh';

  final ValueNotifier<int> revision = ValueNotifier<int>(0);
  final List<RemoteTarget> _targets = <RemoteTarget>[];

  // --- الواي فاي المحلي ---
  HttpServer? _server;
  String lanPin = '';
  int lanPort = kLanPort;
  List<String> lanAddresses = <String>[];
  DateTime? lanLastSeen;

  // --- النت (وسيط مجاني) ---
  bool netOn = false;
  String pairCode = '';
  String relayUrl = kDefaultRelay;
  DateTime? netLastSeen;
  HttpClient? _netClient;
  StreamSubscription<String>? _netSub;
  Timer? _netReconnect;
  final Set<String> _seenCmdIds = <String>{};

  bool get lanOn => _server != null;
  RemoteTarget? get _target => _targets.isEmpty ? null : _targets.last;

  void _bump() => revision.value++;

  void register(RemoteTarget t) {
    _targets.remove(t);
    _targets.add(t);
  }

  void unregister(RemoteTarget t) => _targets.remove(t);

  Map<String, dynamic> _state() {
    final t = _target;
    if (t == null) {
      return <String, dynamic>{
        'app': 'Smakovic TV',
        'inPlayer': false,
        'playing': false,
        'channel': '',
        'volume': 1.0,
        'muted': false,
        'fullscreen': false,
        'count': 0,
      };
    }
    return t.remoteState();
  }

  List<Map<String, dynamic>> _channels(String q) =>
      _target?.remoteChannels(q) ?? const <Map<String, dynamic>>[];

  Future<bool> _command(String cmd, Object? arg) async {
    final t = _target;
    if (t == null) return false;
    try {
      return await t.remoteCommand(cmd, arg);
    } catch (_) {
      return false;
    }
  }

  // ---------- الواي فاي المحلي ----------
  Future<String?> startLan() async {
    if (_server != null) return null;
    final rnd = Random.secure();
    lanPin = (1000 + rnd.nextInt(9000)).toString();
    Object? lastError;
    for (var p = kLanPort; p < kLanPort + 10; p++) {
      try {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, p);
        lanPort = p;
        break;
      } catch (e) {
        lastError = e;
      }
    }
    if (_server == null) {
      return 'ما قدرناش نفتح الريموت المحلي: $lastError';
    }
    lanAddresses = await _localAddresses();
    _server!.listen(_handleLan, onError: (_) {});
    _bump();
    return null;
  }

  Future<void> stopLan() async {
    final s = _server;
    _server = null;
    lanPin = '';
    lanAddresses = <String>[];
    await s?.close(force: true);
    _bump();
  }

  Future<List<String>> _localAddresses() async {
    final out = <String>[];
    try {
      final ifs = await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLoopback: false);
      for (final i in ifs) {
        for (final a in i.addresses) {
          if (!a.isLoopback && !out.contains(a.address)) out.add(a.address);
        }
      }
    } catch (_) {}
    // عناوين الشبكة المنزلية المعتادة الأول.
    out.sort((a, b) {
      int score(String s) => s.startsWith('192.168.')
          ? 0
          : s.startsWith('10.')
              ? 1
              : s.startsWith('172.')
                  ? 2
                  : 3;
      return score(a).compareTo(score(b));
    });
    return out;
  }

  Future<void> _handleLan(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Headers', 'Content-Type');
    res.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    try {
      if (req.method == 'OPTIONS') {
        res.statusCode = 204;
        await res.close();
        return;
      }
      final path = req.uri.path;
      if (path == '/' || path == '/index.html') {
        res.headers.contentType = ContentType.html;
        res.write(_remoteHtmlPage);
        await res.close();
        return;
      }
      if (!path.startsWith('/api/')) {
        res.statusCode = 404;
        await res.close();
        return;
      }
      if (req.uri.queryParameters['pin'] != lanPin) {
        res.statusCode = 403;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(<String, dynamic>{'ok': false, 'error': 'pin'}));
        await res.close();
        return;
      }
      lanLastSeen = DateTime.now();
      _bump();
      res.headers.contentType = ContentType.json;
      if (path == '/api/state') {
        res.write(jsonEncode(<String, dynamic>{'ok': true, ..._state()}));
      } else if (path == '/api/channels') {
        res.write(jsonEncode(<String, dynamic>{
          'ok': true,
          'items': _channels(req.uri.queryParameters['q'] ?? ''),
        }));
      } else if (path == '/api/cmd' && req.method == 'POST') {
        final body = await utf8.decoder.bind(req).join();
        final m = jsonDecode(body) as Map<String, dynamic>;
        final ok = await _command((m['cmd'] ?? '').toString(), m['arg']);
        res.write(jsonEncode(
            <String, dynamic>{'ok': ok, ..._state()}));
      } else {
        res.statusCode = 404;
        res.write(jsonEncode(<String, dynamic>{'ok': false}));
      }
      await res.close();
    } catch (_) {
      try {
        res.statusCode = 500;
        await res.close();
      } catch (_) {}
    }
  }

  // ---------- النت عبر وسيط مجاني ----------
  static String normalizePairCode(String raw) =>
      raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static String formatPairCode(String code) {
    final c = normalizePairCode(code);
    final parts = <String>[];
    for (var i = 0; i < c.length; i += 4) {
      parts.add(c.substring(i, i + 4 > c.length ? c.length : i + 4));
    }
    return parts.join('-').toUpperCase();
  }

  String get _cmdTopic => 'smakovic-tv-${normalizePairCode(pairCode)}-cmd';
  String get _stateTopic =>
      'smakovic-tv-${normalizePairCode(pairCode)}-state';

  Future<String> ensurePairCode() async {
    if (normalizePairCode(pairCode).length >= 24) return pairCode;
    final prefs = await SharedPreferences.getInstance();
    var saved = prefs.getString('remote_pair_code') ?? '';
    if (normalizePairCode(saved).length < 24) {
      final rnd = Random.secure();
      final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
      saved = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      await prefs.setString('remote_pair_code', saved);
    }
    pairCode = saved;
    relayUrl = prefs.getString('remote_relay_url') ?? kDefaultRelay;
    return pairCode;
  }

  Future<String> newPairCode() async {
    final prefs = await SharedPreferences.getInstance();
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    pairCode =
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await prefs.setString('remote_pair_code', pairCode);
    if (netOn) {
      await stopNet();
      await startNet();
    }
    _bump();
    return pairCode;
  }

  Future<String?> startNet() async {
    if (netOn) return null;
    await ensurePairCode();
    netOn = true;
    _bump();
    unawaited(_netListenLoop());
    unawaited(_netPublishState());
    return null;
  }

  Future<void> stopNet() async {
    netOn = false;
    _netReconnect?.cancel();
    await _netSub?.cancel();
    _netSub = null;
    _netClient?.close(force: true);
    _netClient = null;
    _bump();
  }

  Future<void> _netListenLoop() async {
    while (netOn) {
      try {
        _netClient?.close(force: true);
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 15);
        _netClient = client;
        final since = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final uri = Uri.parse(
            '$relayUrl/$_cmdTopic/json?since=$since');
        final req = await client.getUrl(uri);
        req.headers.set('Accept', 'application/x-ndjson');
        final res = await req.close().timeout(const Duration(seconds: 20));
        if (res.statusCode != 200) {
          throw HttpException('relay ${res.statusCode}');
        }
        await for (final line in res
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
          if (!netOn) break;
          if (line.trim().isEmpty) continue;
          Map<String, dynamic> ev;
          try {
            ev = jsonDecode(line) as Map<String, dynamic>;
          } catch (_) {
            continue;
          }
          if (ev['event'] != 'message') continue;
          final msg = (ev['message'] ?? '').toString();
          Map<String, dynamic> m;
          try {
            m = jsonDecode(msg) as Map<String, dynamic>;
          } catch (_) {
            continue;
          }
          final id = (m['id'] ?? '').toString();
          if (id.isNotEmpty) {
            if (_seenCmdIds.contains(id)) continue;
            _seenCmdIds.add(id);
            if (_seenCmdIds.length > 200) {
              _seenCmdIds.remove(_seenCmdIds.first);
            }
          }
          netLastSeen = DateTime.now();
          _bump();
          final cmd = (m['cmd'] ?? '').toString();
          if (cmd == 'channels') {
            await _netPublish(<String, dynamic>{
              'type': 'channels',
              'reqId': m['reqId'],
              'items': _channels((m['arg'] ?? '').toString()),
            });
          } else if (cmd == 'state') {
            await _netPublishState(reqId: m['reqId']);
          } else {
            await _command(cmd, m['arg']);
            await _netPublishState(reqId: m['reqId']);
          }
        }
      } catch (_) {
        // الوسيط وقع أو النت قطع: نعيد المحاولة بهدوء.
      }
      if (!netOn) break;
      await Future<void>.delayed(const Duration(seconds: 5));
    }
  }

  Future<void> _netPublishState({Object? reqId}) =>
      _netPublish(<String, dynamic>{
        'type': 'state',
        'reqId': reqId,
        ..._state(),
      });

  Future<void> _netPublish(Map<String, dynamic> payload) async {
    if (!netOn) return;
    // الوسيط المجاني بيقبل رسالة لحد ٤ كيلوبايت: نقص قائمة القنوات
    // لحد ما تناسب، بدل ما الرسالة تترفض كلها.
    if (payload['items'] is List) {
      final items = List<dynamic>.from(payload['items'] as List);
      while (items.length > 5 &&
          utf8.encode(jsonEncode(<String, dynamic>{
                ...payload,
                'items': items,
              })).length >
              3500) {
        items.removeLast();
      }
      payload = <String, dynamic>{...payload, 'items': items};
    }
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      final req =
          await client.postUrl(Uri.parse('$relayUrl/$_stateTopic'));
      req.headers.set('Cache', 'no');
      req.headers.set('Priority', 'min');
      req.headers.set('Firebase', 'no');
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(payload));
      final res = await req.close().timeout(const Duration(seconds: 15));
      await res.drain<void>();
      client.close(force: true);
    } catch (_) {}
  }
}

/// صفحة ريموت بسيطة تتفتح من متصفح الموبايل على نفس الواي فاي
/// (بديل سريع لو البرنامج مش متثبت على الموبايل). مخصوصة
/// للتحكم في Smakovic TV بس.
const String _remoteHtmlPage = r'''<!DOCTYPE html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>ريموت Smakovic TV</title>
<style>
body{background:#070604;color:#fff;font-family:sans-serif;margin:0;padding:16px;text-align:center}
h1{color:#D4AF37;font-size:22px} .now{color:#F3D27A;min-height:24px;margin:8px}
button{background:#17130C;color:#fff;border:1px solid #D4AF37;border-radius:14px;
padding:16px;font-size:18px;margin:5px;min-width:76px;cursor:pointer}
button:active{background:#3A2E14}
input{background:#17130C;color:#fff;border:1px solid #3A2E14;border-radius:12px;
padding:12px;font-size:17px;margin:5px;width:80%;max-width:340px;text-align:center}
.ch{display:block;width:92%;max-width:440px;margin:6px auto;text-align:right;font-size:16px}
</style></head><body>
<h1>📺 ريموت Smakovic TV</h1>
<div><input id="pin" inputmode="numeric" placeholder="رقم PIN من الشاشة"></div>
<div class="now" id="now">اكتب الـPIN ودوس أي زرار</div>
<div>
<button onclick="cmd('prev')">⏮️ قناة -</button>
<button onclick="cmd('toggle')">⏯️</button>
<button onclick="cmd('next')">قناة + ⏭️</button>
</div><div>
<button onclick="cmd('volDown')">🔉</button>
<button onclick="cmd('mute')">🔇</button>
<button onclick="cmd('volUp')">🔊</button>
<button onclick="cmd('fullscreen')">⛶ ملء الشاشة</button>
</div>
<div><input id="q" placeholder="دوّر على قناة…" oninput="search()"></div>
<div id="list"></div>
<script>
function pin(){return document.getElementById('pin').value.trim();}
async function cmd(c,arg){
  try{
    var r=await fetch('/api/cmd?pin='+encodeURIComponent(pin()),
      {method:'POST',headers:{'Content-Type':'application/json'},
       body:JSON.stringify({cmd:c,arg:arg})});
    var j=await r.json();
    document.getElementById('now').textContent =
      r.ok&&j.ok ? ('📺 '+(j.channel||'—')) : 'الـPIN غلط أو الشاشة مش جاهزة';
  }catch(e){document.getElementById('now').textContent='مش عارف أوصل للشاشة';}
}
var t=null;
function search(){
  clearTimeout(t);
  t=setTimeout(async function(){
    try{
      var q=document.getElementById('q').value;
      var r=await fetch('/api/channels?pin='+encodeURIComponent(pin())+
        '&q='+encodeURIComponent(q));
      var j=await r.json();
      var box=document.getElementById('list'); box.innerHTML='';
      (j.items||[]).forEach(function(it){
        var b=document.createElement('button'); b.className='ch';
        b.textContent=it.name+(it.group?' • '+it.group:'');
        b.onclick=function(){cmd('select',it.id);};
        box.appendChild(b);
      });
    }catch(e){}
  },300);
}
</script></body></html>''';


class SmakovicTvApp extends StatelessWidget {
  const SmakovicTvApp({super.key});
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppSettings.revision,
      builder: (context, _, __) {
        final set = AppSettings.instance;
        return MaterialApp(
          title: 'Smakovic TV',
          debugShowCheckedModeBanner: false,
          theme: _appTheme(set.themeName, set.tvMode),
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            return Directionality(
              textDirection: set.rtl ? TextDirection.rtl : TextDirection.ltr,
              child: MediaQuery(
                data: mq.copyWith(
                    // سقف لحجم الخط عشان الكروت ما تتقصش على أي شاشة.
                    textScaler: TextScaler.linear(
                        (set.fontScale * (set.tvMode ? 1.15 : 1.0))
                            .clamp(0.85, 1.35))),
                child: child ?? const SizedBox.shrink(),
              ),
            );
          },
          home: const HomePage(),
        );
      },
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> implements RemoteTarget {
  String _category = 'شغالة الآن ▶️';
  String _query = '';
  Set<String> _favorites = <String>{};
  final TextEditingController _search = TextEditingController();
  Timer? _searchDebounce;
  Timer? _signalRefresh;
  Map<String, List<XtreamItem>>? _folderGroupsCache;
  List<XtreamItem>? _folderGroupsFor;
  // كاش النتائج: البحث والفرز والأقسام ما يتعادوش مع كل إعادة بناء
  // (ده كان بيعلّق الشاشة مع قوائم M3U الضخمة).
  List<Channel>? _allCache;
  List<String>? _catCache;
  List<Channel>? _visibleCache;
  String _visibleKey = '';
  int _favVersion = 0;
  int _playableCountCache = -1;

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
  String? _userM3uName;
  int _m3uListsCount = 0;

  // فتح ملف M3U/M3U8 من مدير الملفات.
  bool _handlingOpenedFile = false;
  Map<dynamic, dynamic>? _pendingOpenedFile;
  String _lastOpenedFileKey = '';
  DateTime _lastOpenedFileAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    RemoteHub.instance.register(this);
    if (!kIsWeb && Platform.isAndroid) {
      _kOpenFileChannel.setMethodCallHandler(_onOpenFileCall);
    }
    SignalChecker.revision.addListener(_onSignalChanged);
    _loadFavorites();
    _loadUserM3u();
    _loadCachedChannels();
    // تحديث تلقائي كل ما البرنامج يفتح، وكل ٦ ساعات وهو مفتوح.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && AppSettings.instance.autoUpdateChannels) {
        _refreshChannels(manual: false);
      }
      _maybeResumeLastChannel();
      _checkInitialOpenedFile();
    });
    _autoRefreshTimer = Timer.periodic(
      _kAutoRefreshEvery,
      (_) {
        if (AppSettings.instance.autoUpdateChannels) {
          _refreshChannels(manual: false);
        }
      },
    );
  }

  bool _resumedLast = false;

  /// آخر قناة ترجع لوحدها عند الفتح لو صاحب البرنامج فعّلها.
  Future<void> _maybeResumeLastChannel() async {
    if (_resumedLast || !AppSettings.instance.resumeLastChannel) return;
    _resumedLast = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('last_channel');
      if (raw == null || raw.isEmpty || !mounted) return;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final url = (m['url'] ?? '').toString();
      if (url.isEmpty || url.startsWith('/') || url.startsWith('file://')) {
        return;
      }
      final headers = <String, String>{};
      final h = m['headers'];
      if (h is Map) {
        h.forEach((k, v) => headers[k.toString()] = v.toString());
      }
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PlayerPage(
          playable: Playable(
            name: (m['name'] ?? 'آخر قناة').toString(),
            url: url,
            subtitle: (m['subtitle'] ?? '').toString(),
            isLive: true,
            poster: m['poster']?.toString(),
            headers: headers,
            group: (m['group'] ?? '').toString(),
          ),
        ),
      ));
    } catch (_) {}
  }

  void _onSignalChanged() {
    if (_category != 'إشارة قوية 📶') return;
    _signalRefresh?.cancel();
    _signalRefresh = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    RemoteHub.instance.unregister(this);
    SignalChecker.revision.removeListener(_onSignalChanged);
    _signalRefresh?.cancel();
    if (!kIsWeb && Platform.isAndroid) {
      _kOpenFileChannel.setMethodCallHandler(null);
    }
    _autoRefreshTimer?.cancel();
    _searchDebounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  List<Channel> get _allChannels =>
      _allCache ??= <Channel>[..._channels, ..._userChannels];

  void _invalidateHomeCache() {
    _allCache = null;
    _catCache = null;
    _visibleCache = null;
    _playableCountCache = -1;
  }

  List<String> get _categories {
    final cached = _catCache;
    if (cached != null) return cached;
    final present = _allChannels.map((c) => c.category).toSet();
    final known = kCategories
        .where((c) =>
            c == 'الكل' ||
            c == 'شغالة الآن ▶️' ||
            c == 'إشارة قوية 📶' ||
            c == 'المفضلة ⭐' ||
            c == kCatMyList ||
            present.contains(c))
        .toList();
    final extra = present.where((c) => !known.contains(c)).toList()..sort();
    return _catCache = <String>[...known, ...extra];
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
        _invalidateHomeCache();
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
      request.headers
          .set(HttpHeaders.acceptEncodingHeader, 'gzip, deflate');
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
        _invalidateHomeCache();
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
    _favVersion++;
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
    final key =
        '$_category|${_query.trim()}|$_favVersion|${_channels.length}|${_userChannels.length}|${identityHashCode(_channels)}|${identityHashCode(_userChannels)}|${_category == 'إشارة قوية 📶' ? SignalChecker.revision.value : 0}';
    final cached = _visibleCache;
    if (cached != null && _visibleKey == key) return cached;
    Iterable<Channel> list = _allChannels;
    if (_category == 'شغالة الآن ▶️') {
      list = list.where((c) => c.playable);
    } else if (_category == 'إشارة قوية 📶') {
      list = list.where((c) =>
          c.playable &&
          SignalChecker.instance.info(c.stream ?? '')?.status ==
              kSignalFast);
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
    final out = list.toList();
    // قائمة M3U بترتيبها الأصلي في الملف زي برامج IPTV، من غير فرز.
    if (_category == 'إشارة قوية 📶') {
      // الأسرع استجابة الأول.
      out.sort((a, b) => (SignalChecker.instance.info(a.stream ?? '')?.ms ??
              1 << 30)
          .compareTo(
              SignalChecker.instance.info(b.stream ?? '')?.ms ?? 1 << 30));
    } else if (_category != kCatMyList) {
      out.sort((a, b) {
        if (a.playable != b.playable) return a.playable ? -1 : 1;
        return a.name.compareTo(b.name);
      });
    }
    _visibleKey = key;
    return _visibleCache = out;
  }


  /// البرنامج اتفتح من ملف M3U/M3U8 في مدير الملفات (cold start).
  Future<void> _checkInitialOpenedFile() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final raw = await _kOpenFileChannel
          .invokeMethod<dynamic>('getInitialIntent');
      if (raw is Map && mounted) {
        await _handleOpenedFile(Map<dynamic, dynamic>.from(raw));
      }
    } catch (_) {}
  }

  /// ملف اتفتح والبرنامج شغال أصلًا (warm start / onNewIntent).
  Future<dynamic> _onOpenFileCall(MethodCall call) async {
    if (call.method == 'onOpenFile' && call.arguments is Map) {
      await _handleOpenedFile(
          Map<dynamic, dynamic>.from(call.arguments as Map));
    }
    return null;
  }

  String _openedListName(String rawName, String uri) {
    var name = rawName.trim();
    if (name.isEmpty) name = _nameFromUrl(uri);
    try {
      name = Uri.decodeComponent(name);
    } catch (_) {}
    name = name.split('/').last.split('\\').last.trim();
    name = name.replaceAll(
        RegExp(r'\.(m3u8|m3u)$', caseSensitive: false), '');
    if (name.isEmpty || name == '.' || name == '..') {
      name = 'قائمة من ملف';
    }
    return name;
  }

  /// حفظ القائمة المستوردة كقائمة جديدة باسم الملف وتفعيلها على طول.
  Future<M3uListEntry> _saveOpenedM3uList(
      M3uFetchResult fetched, String name, String sourceUrl) async {
    final lists = await loadM3uLists();
    final taken = lists.map((e) => e.name).toSet();
    var unique = name;
    var n = 2;
    while (taken.contains(unique)) {
      unique = '$name (${n++})';
    }
    final entry = M3uListEntry(
      id: _newEntryId(),
      name: unique,
      source: fetched.source,
      atMs: DateTime.now().millisecondsSinceEpoch,
      epgUrl: fetched.epgUrl,
      sourceUrl: sourceUrl,
      count: fetched.count,
      pendingTempPath: fetched.tempPath,
    );
    await saveM3uLists(<M3uListEntry>[...lists, entry], entry.id);
    return entry;
  }

  Future<void> _showOpenedList(M3uListEntry entry, int count) async {
    await _loadUserM3u();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _category = kCatMyList;
      _query = '';
      _search.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content:
              Text('اتفتحت واتحفظت ${entry.name} ✅ $count قناة/محتوى')),
    );
  }

  /// بث مباشر واحد: يسأله يشغّله على طول ولا يضيفه كقناة محفوظة.
  Future<String?> _askDirectStream(String name) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('بث مباشر M3U8 📡'),
        content: Text(
            '«$name» ده بث قناة واحدة مش قائمة قنوات.\nتحب تشغّله على طول ولا تضيفه كقناة محفوظة في قوائمك؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(ctx, 'add'),
            icon: const Icon(Icons.playlist_add),
            label: const Text('ضيفها كقناة'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, 'play'),
            icon: const Icon(Icons.play_arrow),
            label: const Text('شغّل على طول'),
          ),
        ],
      ),
    );
  }

  void _playOpenedStream(String name, String url) {
    if (!mounted || url.isEmpty) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          playable: Playable(
            name: name,
            url: url,
            subtitle: 'بث M3U8 مباشر 📡',
            isLive: true,
            group: 'M3U8 📡',
          ),
        ),
      ),
    );
  }

  /// استيراد ملف/رابط M3U أو M3U8 جاي من بره البرنامج: قائمة
  /// القنوات بتتحفظ جديدة باسم الملف وتتفتح على طول، والبث
  /// المباشر الواحد بيسأل تشغيل ولا إضافة.
  Future<void> _handleOpenedFile(Map<dynamic, dynamic> data,
      {bool fromPending = false}) async {
    final uri = (data['uri'] ?? '').toString().trim();
    final localPath = (data['localPath'] ?? '').toString().trim();
    final rawName = (data['name'] ?? '').toString().trim();
    if (uri.isEmpty && localPath.isEmpty) return;
    final key = '$uri|$localPath|$rawName';
    final now = DateTime.now();
    if (!fromPending &&
        key == _lastOpenedFileKey &&
        now.difference(_lastOpenedFileAt).inSeconds < 5) {
      return;
    }
    _lastOpenedFileKey = key;
    _lastOpenedFileAt = now;
    if (_handlingOpenedFile) {
      _pendingOpenedFile = data;
      return;
    }
    _handlingOpenedFile = true;
    final name = _openedListName(rawName, uri);
    final fileLabel = rawName.isNotEmpty ? rawName : '$name.m3u';
    final progress = ValueNotifier<String>('بيقرا $fileLabel…');
    final cancelToken = PlaylistCancelToken();
    var lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
    void onProgress(int bytes, int channels) {
      final t = DateTime.now();
      if (t.difference(lastProgressAt).inMilliseconds < 250) return;
      lastProgressAt = t;
      final mb = bytes > 0
          ? ' • ${(bytes / (1024 * 1024)).toStringAsFixed(1)} ميجا'
          : '';
      progress.value = 'بيستورد $fileLabel… لقينا $channels قناة$mb';
    }

    var dialogOpen = false;
    void closeProgress() {
      if (dialogOpen && mounted) {
        dialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    try {
      if (!mounted) return;
      dialogOpen = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => PopScope(
          canPop: false,
          child: AlertDialog(
          title: const Text('فتح ملف M3U/M3U8 📂'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
              ValueListenableBuilder<String>(
                valueListenable: progress,
                builder: (_, value, __) => Text(value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                cancelToken.cancel();
                progress.value = 'بيتلغي الاستيراد…';
              },
              child: const Text('إلغاء الاستيراد'),
            ),
          ],
          ),
        ),
      );
      final isHttp = uri.startsWith('http://') || uri.startsWith('https://');
      if (isHttp && localPath.isEmpty) {
        final fetched = await fetchM3uFromUrl(
          uri,
          preferredName: name,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        closeProgress();
        if (!mounted) return;
        if (fetched.source.contains('📡')) {
          // بث M3U8 مباشر واحد.
          final choice = await _askDirectStream(name);
          if (!mounted) return;
          if (choice == 'play') {
            try {
              final temp = File(fetched.tempPath);
              if (await temp.exists()) await temp.delete();
            } catch (_) {}
            _playOpenedStream(name, uri);
          } else if (choice == 'add') {
            final entry = await _saveOpenedM3uList(fetched, name, uri);
            await _showOpenedList(entry, fetched.count);
          }
          return;
        }
        final entry = await _saveOpenedM3uList(fetched, name, uri);
        await _showOpenedList(entry, fetched.count);
        return;
      }
      if (localPath.isEmpty) {
        throw const PlaylistFetchException(
            'ما قدرناش نوصل للملف ده. جرّب تفتحه تاني من مدير الملفات، أو ضيفه من جوه البرنامج من «قوائم M3U/M3U8».');
      }
      var bytes = 0;
      final lines = File(localPath)
          .openRead()
          .map((chunk) {
            bytes += chunk.length;
            return chunk;
          })
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter());
      final fetched = await parseM3uLinesToTemp(
        lines,
        source: 'ملف $fileLabel',
        onProgress: onProgress,
        bytesSoFar: () => bytes,
        cancelToken: cancelToken,
      );
      closeProgress();
      if (!mounted) return;
      if (fetched.isHlsStream) {
        final choice = await _askDirectStream(name);
        if (!mounted) return;
        if (choice == 'play') {
          _playOpenedStream(name, localPath);
        } else if (choice == 'add') {
          // نسخة دائمة جوه البرنامج عشان القناة تفضل شغالة.
          final docs = await getApplicationDocumentsDirectory();
          final dir = Directory('${docs.path}/smakovic_tv_m3u');
          if (!await dir.exists()) await dir.create(recursive: true);
          final dest = File(
              '${dir.path}/opened_${DateTime.now().microsecondsSinceEpoch}.m3u8');
          await File(localPath).openRead().pipe(dest.openWrite());
          final single = await writeChannelsToTemp(
            <Channel>[
              Channel(name, 'M3U8 📡', '', dest.path, null, true),
            ],
            source: 'ملف $fileLabel',
          );
          final entry = await _saveOpenedM3uList(single, name, '');
          await _showOpenedList(entry, single.count);
        }
        return;
      }
      final entry = await _saveOpenedM3uList(fetched, name, '');
      await _showOpenedList(entry, fetched.count);
    } on PlaylistFetchException catch (e) {
      closeProgress();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } catch (_) {
      closeProgress();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'ما قدرناش نقرا الملف ده. اتأكد إنه ملف M3U/M3U8 وحاول تاني.')),
        );
      }
    } finally {
      closeProgress();
      Future<void>.delayed(const Duration(milliseconds: 600), progress.dispose);
      _handlingOpenedFile = false;
      final pending = _pendingOpenedFile;
      _pendingOpenedFile = null;
      if (pending != null && mounted) {
        // ملف تاني اتفتح أثناء الاستيراد: نعالجه بعده على طول.
        unawaited(_handleOpenedFile(pending, fromPending: true));
      }
    }
  }

  Future<void> _loadUserM3u() async {
    try {
      final lists = await loadM3uLists();
      final active = await activeM3uList();
      final channels =
          active == null ? <Channel>[] : await loadM3uChannels(active);
      if (!mounted) return;
      setState(() {
        _invalidateHomeCache();
        _m3uListsCount = lists.length;
        if (active == null) {
          _userChannels = <Channel>[];
          _userM3uSource = null;
          _userM3uAt = null;
          _userM3uName = null;
          if (_category == kCatMyList) _category = 'شغالة الآن ▶️';
        } else {
          _userChannels = channels;
          _userM3uSource = active.source;
          _userM3uName = active.name;
          _userM3uAt = active.atMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(active.atMs)
              : null;
        }
      });
    } catch (_) {
      // القائمة الأصلية تفضل شغالة.
    }
  }

  Future<void> _openMyList() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const M3uListsPage()),
    );
    if (!mounted) return;
    await _loadUserM3u();
    if (changed == true && _userChannels.isNotEmpty && mounted) {
      setState(() {
        _category = kCatMyList;
        _query = '';
        _search.clear();
      });
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsPage()),
    );
    if (!mounted) return;
    await _loadFavorites();
    await _loadUserM3u();
    if (mounted) setState(() {});
  }


  // ----- ريموت الموبايل: الشاشة الرئيسية هدف احتياطي -----
  List<Channel> get _remoteList =>
      _allChannels.where((c) => c.playable && c.kind == 'live').toList();

  @override
  Map<String, dynamic> remoteState() => <String, dynamic>{
        'app': 'Smakovic TV',
        'inPlayer': false,
        'playing': false,
        'channel': '',
        'volume': 1.0,
        'muted': false,
        'fullscreen': false,
        'count': _remoteList.length,
      };

  @override
  List<Map<String, dynamic>> remoteChannels(String query) {
    final q = query.trim().toLowerCase();
    final list = _remoteList;
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < list.length && out.length < 100; i++) {
      final c = list[i];
      if (q.isEmpty ||
          c.name.toLowerCase().contains(q) ||
          c.category.toLowerCase().contains(q)) {
        out.add(<String, dynamic>{
          'id': i,
          'name': c.name,
          'group': c.category,
          'current': false,
        });
      }
    }
    return out;
  }

  @override
  Future<bool> remoteCommand(String cmd, Object? arg) async {
    if (!mounted) return false;
    final list = _remoteList;
    if (list.isEmpty) return false;
    switch (cmd) {
      case 'select':
        final i = arg is num ? arg.toInt() : int.tryParse('$arg') ?? -1;
        if (i < 0 || i >= list.length) return false;
        _open(list[i]);
        return true;
      case 'next':
      case 'toggle':
      case 'play':
        _open(list.first);
        return true;
      default:
        return false;
    }
  }

  void _open(Channel ch) {
    if (ch.playable) {
      // قائمة التنقل جوه المشغل: القنوات الشغالة الظاهرة دلوقتي بنفس ترتيبها،
      // عشان يقدر ينقل للقناة اللي قبلها/بعدها من غير ما يخرج للقائمة.
      // كل قنوات نفس المصدر بمجموعاتها عشان لوحة Groups جوه المشغل.
      var queue = _allChannels
          .where((c) =>
              c.playable && c.kind == ch.kind && c.isUser == ch.isUser)
          .toList();
      if (!queue.contains(ch)) queue = <Channel>[ch];
      final idx = queue.indexOf(ch);
      final playlist = queue.map(Playable.fromChannel).toList();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PlayerPage(
            playable: Playable.fromChannel(
              ch,
              playlist: playlist,
              index: idx < 0 ? 0 : idx,
            ),
          ),
        ),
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

  Widget _channelCard(Channel ch) {
    final fav = _favorites.contains(ch.favKey);
    return _FocusRing(
      child: Card(
        color: kLuxSurface,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: ch.playable ? kGold : kLuxBorder,
            width: ch.playable ? 1.4 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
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
                          cacheWidth: legacyCacheWidth(96),
                          filterQuality: FilterQuality.low,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => Icon(
                            ch.playable
                                ? Icons.play_circle_fill
                                : Icons.satellite_alt,
                            color: kGold,
                            size: 30,
                          ),
                        ),
                      )
                    else
                      Icon(
                        ch.playable
                            ? Icons.play_circle_fill
                            : Icons.satellite_alt,
                        color: ch.playable ? kGold : Colors.white54,
                        size: 30,
                      ),
                    const Spacer(),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        fav ? Icons.star : Icons.star_border,
                        color: fav ? kGold : Colors.white54,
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(color: Colors.white60, fontSize: 12)),
                Text(ch.isUser ? '📂 من قائمتك' : '📡 ${ch.freq}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(color: Colors.white60, fontSize: 12)),
                const SizedBox(height: 6),
                if (ch.playable) ...[
                  SignalBars(url: ch.stream ?? '', headers: ch.headers),
                  const SizedBox(height: 6),
                ],
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: ch.playable
                        ? const Color(0xFF3A2E14)
                        : const Color(0xFF26221C),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    ch.isUser
                        ? 'من قائمتك ▶️'
                        : (ch.playable ? 'بث مباشر ▶️' : 'غير متاحة أونلاين'),
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final channels = _visible;
    if (_playableCountCache < 0) {
      _playableCountCache = _channels.where((c) => c.playable).length;
    }
    final playableCount = _playableCountCache;
    final screen = _Screen.of(context);
    final pad = screen.pad;
    // صف أفقي للقنوات الشغالة (زي الموكاب) من غير ما يلغي الشبكة.
    final liveRow = _category == 'شغالة الآن ▶️' && _query.trim().isEmpty
        ? channels
        : const <Channel>[];
    return Scaffold(
      body: _WatermarkBackground(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1920),
            child: CustomScrollView(
              // شبكة افتراضية (Sliver) بتتبني على قد اللي باين بس،
              // فالقوائم الضخمة ما تعلّقش التمرير.
              cacheExtent: legacyDeviceActive ? 240 : 480,
              slivers: [
                SliverToBoxAdapter(
                  child: _LuxuryHeader(
                    subtitle: 'قنوات مجانية قانونية • IPTV باشتراكك',
                    actions: [
                      IconButton(
                        tooltip: 'IPTV اشتراكي',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const IptvPage()),
                        ),
                        icon: const Icon(Icons.satellite_alt, color: kGold),
                      ),
                      IconButton(
                        tooltip: 'قوائم M3U / M3U8 بتاعتي',
                        onPressed: _openMyList,
                        icon: const Icon(Icons.folder_open, color: kGold),
                      ),
                      IconButton(
                        tooltip: 'مباريات اليوم ⚽',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const MatchesTodayPage()),
                        ),
                        icon: const Icon(Icons.sports_soccer, color: kGold),
                      ),
                      IconButton(
                        tooltip: 'ريموت الموبايل 📱',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const RemotePage()),
                        ),
                        icon: const Icon(Icons.settings_remote,
                            color: kGold),
                      ),
                      IconButton(
                        tooltip: 'الإعدادات ⚙️',
                        onPressed: _openSettings,
                        icon: const Icon(Icons.settings, color: kGold),
                      ),
                      IconButton(
                        tooltip: 'تحديث القنوات',
                        onPressed: _updating
                            ? null
                            : () => _refreshChannels(manual: true),
                        icon: _updating
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2.4),
                              )
                            : const Icon(Icons.refresh, color: kGold),
                      ),
                    ],
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(pad, 6, pad, 6),
                    child: TextField(
                      controller: _search,
                      onChanged: (v) {
                        // مهلة قصيرة: البحث ما يشتغلش مع كل حرف.
                        _searchDebounce?.cancel();
                        _searchDebounce =
                            Timer(const Duration(milliseconds: 180), () {
                          if (mounted) setState(() => _query = v);
                        });
                      },
                      decoration: InputDecoration(
                        hintText: 'دوّر على قناة أو تردد…',
                        prefixIcon: const Icon(Icons.search, color: kGold),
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
                        fillColor: kLuxSurface,
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: const BorderSide(color: kLuxBorder),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: const BorderSide(color: kGold),
                        ),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 54,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.symmetric(horizontal: pad - 4),
                      itemCount: _categories.length,
                      itemBuilder: (context, i) {
                        final cat = _categories[i];
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 8),
                          child: ChoiceChip(
                            label: Text(cat),
                            selected: cat == _category,
                            selectedColor: kGold,
                            labelStyle: TextStyle(
                              color: cat == _category
                                  ? Colors.black
                                  : Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                            side: const BorderSide(color: kLuxBorder),
                            backgroundColor: kLuxSurface,
                            onSelected: (_) =>
                                setState(() => _category = cat),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: pad, vertical: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.live_tv, size: 18, color: kGold),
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
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: pad, vertical: 4),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: kGold,
                            foregroundColor: Colors.black,
                            minimumSize: Size(
                                screen.isPhone ? 150 : 210, 48),
                          ),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const IptvPage()),
                          ),
                          icon: const Icon(Icons.satellite_alt),
                          label: const Text('IPTV اشتراكي 📡'),
                        ),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            minimumSize: Size(
                                screen.isPhone ? 170 : 260, 48),
                          ),
                          onPressed: _openMyList,
                          icon: const Icon(Icons.folder_open),
                          label: Text(_userChannels.isEmpty
                              ? 'قوائم M3U/M3U8 📂 ضيف قائمتك'
                              : '📂 ${_userM3uName ?? 'قائمتي'} • ${_userChannels.length}'
                                  '${_m3uListsCount > 1 ? ' • $_m3uListsCount قوائم' : ''}'),
                        ),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            minimumSize: Size(
                                screen.isPhone ? 170 : 220, 48),
                          ),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const MatchesTodayPage()),
                          ),
                          icon: const Icon(Icons.sports_soccer),
                          label: const Text('مباريات اليوم ⚽'),
                        ),
                      ],
                    ),
                  ),
                ),
                if (liveRow.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(pad, 14, pad, 8),
                      child: const Text('شغالة الآن ▶️',
                          style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 18,
                              color: kGoldLight)),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: screen.isPhone ? 196 : 224,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.symmetric(horizontal: pad - 4),
                        itemCount: liveRow.length,
                        itemBuilder: (context, i) => Container(
                          width: screen.isPhone ? 158 : 196,
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: _channelCard(liveRow[i]),
                        ),
                      ),
                    ),
                  ),
                ],
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(pad, 16, pad, 8),
                    child: Text(_category,
                        style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 18,
                            color: kGoldLight)),
                  ),
                ),
                if (channels.isEmpty)
                  SliverToBoxAdapter(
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
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 4, pad, 28),
                    sliver: SliverGrid.builder(
                      // أعمدة تتدرج مع عرض الشاشة تلقائيًا: موبايل
                      // وتابلت وويندوز وشاشات أندرويد كبيرة.
                      gridDelegate:
                          SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: screen.cardMaxWidth,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: 1.02,
                      ),
                      itemCount: channels.length,
                      itemBuilder: (context, i) =>
                          _channelCard(channels[i]),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PlayerPage extends StatefulWidget {
  final Playable playable;
  const PlayerPage({super.key, required this.playable});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage>
    with WidgetsBindingObserver
    implements RemoteTarget {
  VideoPlayerController? _controller;
  late Playable _current;
  int _index = 0;
  int _session = 0; // بيبطل أي محاولة قديمة لما ننقل قناة أو نخرج
  bool _loading = true;
  bool _buffering = false;
  bool _reconnecting = false;
  bool _userPaused = false;
  bool _fullscreen = false;
  bool _inPip = false;
  bool? _lastPipPlaying;
  int _lastPipAspectW = 0;
  int _lastPipAspectH = 0;
  int _reconnectRound = 0;
  DateTime? _bufferingSince;
  DateTime? _stableSince;
  DateTime _lastWakelock = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastHoverArm = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _watchdog;
  Timer? _toastTimer;
  Timer? _pipRetryTimer; // إعادة محاولة صامتة والبث واقف في PiP
  Timer? _errorHideTimer; // كارت الخطأ يختفي لوحده بعد شوية
  bool _errorDismissed = false; // المستخدم قفل كارت الخطأ بنفسه
  bool _statusDismissed = false; // المستخدم قفل كارت إعادة الاتصال
  bool _statusPainted = false; // كارت الحالة اترسم لتعليق الحالي خلاص
  bool _starting = false; // محاولة تشغيل جارية، ما نتدخلش فوقها
  Duration _lastProgressPosition = Duration.zero;
  DateTime? _lastProgressAt; // آخر مرة وقت التشغيل اتحرك فعلًا
  String? _toast;
  String? _error;
  String? _lastPlayError; // وصف خطأ المشغل الخام لتصنيف الكودك
  bool _showControls = true;
  Timer? _hideTimer;
  List<HlsVariant> _variants = <HlsVariant>[];
  String _qualityLabel = 'تلقائي (أعلى جودة)';
  bool _qualityAutoApplied = false;
  bool _playingStarted = false;
  // علاج التقطيع: عدّ مرات التعليق في نافذة قصيرة، ونزول الجودة
  // تلقائيًا بدل إعادة التحميل الكاملة كل مرة.
  VideoPlayerController? _prevController; // آخر صورة ثابتة أثناء التبديل
  bool _activeHasFrame = false; // المشغل الجديد وصلته أول صورة فعلًا
  int _variantIndex = -1; // -1 = تلقائي (رابط master)
  int _stallCount = 0;
  DateTime? _stallWindowStart;
  bool _stallCounted = false;
  bool _gentleTried = false;
  bool _quietStart = false;
  Duration _lastPosition = Duration.zero;
  DateTime? _positionFrozenSince;
  final Stopwatch _startWatch = Stopwatch();
  double _speed = 1.0;
  double _preMuteVolume = 1.0;
  DateTime _lastResumeSave = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastTickUi = DateTime.fromMillisecondsSinceEpoch(0);
  bool _resumed = false;
  // لوحة Groups الجانبية فوق القناة الشغالة (زي برامج IPTV).
  bool _panelOpen = false;
  String? _panelGroup; // null = قائمة المجموعات
  String _panelQuery = '';
  final TextEditingController _panelSearch = TextEditingController();
  final ScrollController _panelScroll = ScrollController();
  Timer? _clockTimer;
  Timer? _panelDebounce;

  Playable get _p => _current;
  List<Playable> get _queue => widget.playable.playlist;
  bool get _hasQueue => _queue.length > 1;

  /// القناة شغالة فعلًا؟ على ويندوز المشغل ساعات يعلن خطأ والصورة
  /// ماشية وراه، فالحكم هنا لحركة وقت التشغيل نفسها مش لعلم الخطأ:
  /// الوقت بيتحرك من قريب والمشغل بيقول إنه بيشغّل = شغالة،
  /// وممنوع أي كارت خطأ يطلع فوقها.
  bool get _actuallyPlaying => _playingNow();

  bool _playingNow({bool includePrev = true}) {
    final at = _lastProgressAt;
    if (at == null ||
        DateTime.now().difference(at) > const Duration(seconds: 5)) {
      return false;
    }
    final controllers = <VideoPlayerController?>[
      _controller,
      if (includePrev) _prevController,
    ];
    for (final c in controllers) {
      if (c != null && c.value.isInitialized && c.value.isPlaying) {
        return true;
      }
    }
    return false;
  }

  void _noteProgress(VideoPlayerController? c, {bool active = true}) {
    if (c == null || !c.value.isInitialized) return;
    final pos = c.value.position;
    if (pos > _lastProgressPosition) {
      _lastProgressPosition = pos;
      _lastProgressAt = DateTime.now();
    } else if (pos < _lastProgressPosition - const Duration(seconds: 30)) {
      // قفزة لورا كبيرة (قناة جديدة/استئناف): نبدأ العد من هنا.
      _lastProgressPosition = pos;
    }
    // الصورة ماشية يبقى أي خطأ متسجل قديم وكاذب: نمسحه فورًا.
    if (active && _error != null && _playingNow(includePrev: false)) {
      _error = null;
      _errorDismissed = false;
      _reconnecting = false;
      _buffering = false;
      _reconnectRound = 0;
      _errorHideTimer?.cancel();
      if (mounted) setState(() {});
    }
  }

  /// تسجيل خطأ للعرض: ما يتسجلش أصلًا والقناة شغالة فعلًا، ولو
  /// اتسجل الكارت صغير على جنب وبيختفي لوحده بعد ١٢ ثانية.
  void _setError(String text) {
    // الحكم للمشغل الحالي نفسه، مش لآخر صورة من القناة اللي قبلها.
    if (_playingNow(includePrev: false)) {
      _error = null;
      _reconnecting = false;
      _buffering = false;
      return;
    }
    _error = text;
    _errorDismissed = false;
    _showControls = true;
    _errorHideTimer?.cancel();
    _errorHideTimer = Timer(const Duration(seconds: 12), () {
      if (mounted && _error != null) {
        setState(() => _errorDismissed = true);
      }
    });
  }

  void _dismissErrorCard() {
    _errorHideTimer?.cancel();
    if (mounted) setState(() => _errorDismissed = true);
  }

  @override
  void initState() {
    super.initState();
    _current = widget.playable;
    if (_queue.isNotEmpty) {
      _index = widget.playable.index.clamp(0, _queue.length - 1);
      _current = _queue[_index];
    }
    WidgetsBinding.instance.addObserver(this);
    _initPip();
    // الشاشة تفضل شغالة طول ما المشغل مفتوح (قناة/فيلم/مسلسل/ميديا)،
    // وبتتفك في dispose لما يخرج من المشغل.
    _keepScreenOn();
    // ملء الشاشة التلقائي من الإعدادات: يفتح المشغل مغمور وعرضي.
    _fullscreen = AppSettings.instance.autoFullscreen;
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    SystemChrome.setPreferredOrientations(_fullscreen
        ? const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]
        : const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
            DeviceOrientation.portraitUp,
          ]);
    _qualityLabel = switch (AppSettings.instance.defaultQuality) {
      'highest' => 'أعلى جودة دايمًا',
      'lowest' => 'أقل جودة (نت ضعيف)',
      _ => 'تلقائي (أعلى جودة)',
    };
    _watchdog = Timer.periodic(const Duration(seconds: 2), (_) => _watch());
    // الساعة بتتحدث بس واللوحة مفتوحة؛ إعادة بناء المشغل كل ثانية
    // كانت بتتعب الأجهزة الضعيفة على الفاضي.
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _panelOpen) setState(() {});
    });
    RemoteHub.instance.register(this);
    _start(_p.url);
    _loadVariants();
  }

  void _keepScreenOn() {
    _lastWakelock = DateTime.now();
    if (AppSettings.instance.keepScreenOn) {
      WakelockPlus.enable().catchError((_) {});
    } else {
      WakelockPlus.disable().catchError((_) {});
    }
  }


  // ----- صورة داخل صورة (PiP) -----
  void _initPip() {
    if (kIsWeb || !Platform.isAndroid) return;
    _kPipChannel.setMethodCallHandler((call) async {
      if (call.method == 'onPipModeChanged') {
        final inPip = call.arguments == true;
        if (mounted) {
          setState(() {
            _inPip = inPip;
            if (inPip) {
              // شباك صغير: فيديو بس، من غير أزرار ولا لوحة.
              _showControls = false;
              _panelOpen = false;
            } else {
              _pipRetryTimer?.cancel();
              // رجعنا للبرنامج: الشاشة تكبر والتشغيل يكمل
              // من نفس المشغل، من غير أي إعادة تحميل.
              _showControls = true;
              _armHide();
              _keepScreenOn();
              final c = _controller;
              if (!_userPaused &&
                  c != null &&
                  c.value.isInitialized &&
                  !c.value.isPlaying &&
                  _error == null &&
                  !_loading) {
                c.play().catchError((_) {});
              }
            }
          });
        }
      } else if (call.method == 'onPipAction' &&
          call.arguments == 'togglePlayPause') {
        await _togglePlayPause();
      }
      return null;
    });
    _syncPipParams(force: true);
  }

  /// البث وقف واحنا في PiP: نكمل محاولة في صمت كل شوية، من غير
  /// بطاقة خطأ تغطي الشباك الصغير. لو رجع للبرنامج قبل ما يشتغل،
  /// بطاقة الخطأ بتظهر له هناك بالرسالة والأزرار.
  void _schedulePipSilentRetry() {
    if (!_inPip || !_p.isLive || _userPaused) return;
    _pipRetryTimer?.cancel();
    _pipRetryTimer = Timer(const Duration(seconds: 15), () {
      if (!mounted || !_inPip || _userPaused || _error == null) return;
      _reconnectRound = 0;
      unawaited(_start(_p.url, quiet: true));
    });
  }

  /// يبعت لMainActivity حالة التشغيل وأبعاد الفيديو وإعداد الدخول
  /// التلقائي، عشان الخروج من البرنامج يدخل PiP لوحده لو مفعّل.
  void _syncPipParams({bool force = false}) {
    if (kIsWeb || !Platform.isAndroid) return;
    final c = _controller;
    final playing = c != null &&
        c.value.isInitialized &&
        c.value.isPlaying &&
        !_userPaused;
    var w = 16;
    var h = 9;
    if (c != null && c.value.isInitialized && c.value.size.width > 0) {
      w = c.value.size.width.round();
      h = c.value.size.height.round();
      if (h <= 0) h = 9;
    }
    if (!force &&
        playing == _lastPipPlaying &&
        w == _lastPipAspectW &&
        h == _lastPipAspectH) {
      return;
    }
    _lastPipPlaying = playing;
    _lastPipAspectW = w;
    _lastPipAspectH = h;
    _kPipChannel.invokeMethod<void>('setPipParams', <String, dynamic>{
      'autoEnter': AppSettings.instance.pipAuto,
      'playing': playing,
      'aspectWidth': w,
      'aspectHeight': h,
    }).catchError((_) {});
  }

  Future<void> _enterPip() async {
    void tell(String msg) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    }

    if (kIsWeb || !Platform.isAndroid) {
      tell('صورة داخل صورة متاحة على أندرويد 8 أو أحدث بس');
      return;
    }
    final c = _controller;
    if (c == null || !c.value.isInitialized || _error != null) {
      tell('استنى القناة تشتغل الأول وبعدين دوس صورة داخل صورة');
      return;
    }
    if (_userPaused || !c.value.isPlaying) {
      _userPaused = false;
      await c.play().catchError((_) {});
    }
    _syncPipParams(force: true);
    String? result;
    try {
      result = await _kPipChannel
          .invokeMethod<String>('enterPip')
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      result = 'error';
    }
    if (result == 'ok') return;
    if (result == 'unsupported') {
      tell('جهازك مش بيدعم صورة داخل صورة: دي محتاجة أندرويد 8 '
          'أو أحدث وجهاز بيدعمها');
    } else if (result == 'disabled') {
      tell('صورة داخل صورة مقفولة للبرنامج من إعدادات الجهاز: '
          'افتح إعدادات التطبيقات ← Smakovic TV وفعّلها');
    } else {
      tell('ما عرفناش ندخل صورة داخل صورة دلوقتي، جرّب تاني');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // ما نوقفش البث لما البرنامج يتصغر أو يدخل صورة داخل صورة؛
    // ولما نرجع نكمل من نفس المشغل من غير إعادة تحميل.
    if (state == AppLifecycleState.resumed) {
      _keepScreenOn();
    }
    if (state == AppLifecycleState.resumed && !_userPaused) {
      final c = _controller;
      if (c != null &&
          c.value.isInitialized &&
          !c.value.isPlaying &&
          _error == null &&
          !_loading) {
        c.play().catchError((_) {});
      }
    }
  }

  /// روابط بديلة للبث المباشر: لو الرابط .ts نجرب .m3u8 والعكس،
  /// لأن سيرفرات كتير بتشتغل بصيغة وبتفشل بالتانية على نفس القناة.
  /// بدائل أخف لملف/فيلم MP4 وغيره: نسخة MP4 بدل MKV/AVI/MOV،
  /// ولو الرابط فيه علامات جودة/كودك تقيل (1080/2160/HEVC/H265/AV1)
  /// نجرب نسخة أخف (720/480 وH.264) لو السيرفر بيقدمها بنفس الاسم.
  /// بتتجرب بس لو الأصل فشل، فمفيش أي تأثير لو شغال.
  List<String> _lighterAlternatives(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return const <String>[];
    final out = <String>[];
    void add(String candidate) {
      if (candidate != url && !out.contains(candidate)) out.add(candidate);
    }

    final path = uri.path;
    final lower = path.toLowerCase();
    // حاوية تقيلة/غير مضمونة على القديم -> نفس الاسم MP4 (H.264/AAC غالبًا).
    for (final ext in const ['.mkv', '.avi', '.mov', '.wmv', '.webm']) {
      if (lower.endsWith(ext)) {
        add(uri
            .replace(path: '${path.substring(0, path.length - ext.length)}.mp4')
            .toString());
      }
    }
    String lighten(String text, {required bool codec, required bool res}) {
      var t = text;
      if (codec) {
        t = t.replaceAll(
            RegExp(r'hevc|h265|x265|av1', caseSensitive: false), 'h264');
        t = t.replaceAll(RegExp(r'10bit|10-bit', caseSensitive: false), '8bit');
      }
      if (res) {
        // الترتيب مهم: 720 تنزل 480 الأول عشان 1080 ما تنزلش درجتين.
        t = t.replaceAll(RegExp(r'720p', caseSensitive: false), '480p');
        t = t.replaceAll(RegExp(r'1080p?', caseSensitive: false), '720p');
        t = t.replaceAll(RegExp(r'1440p?', caseSensitive: false), '720p');
        t = t.replaceAll(
            RegExp(r'2160p?|4k|uhd', caseSensitive: false), '720p');
      }
      return t;
    }

    final hasCodec = RegExp(r'hevc|h265|x265|av1|10-?bit', caseSensitive: false)
        .hasMatch('$path?${uri.query}');
    final hasRes = RegExp(r'2160|1440|1080|720p|4k|uhd', caseSensitive: false)
        .hasMatch('$path?${uri.query}');
    if (hasCodec || hasRes) {
      for (final combo in const [
        (true, false),
        (false, true),
        (true, true),
      ]) {
        if ((combo.$1 && !hasCodec) || (combo.$2 && !hasRes)) continue;
        add(uri
            .replace(
              path: lighten(path, codec: combo.$1, res: combo.$2),
              query: uri.query.isEmpty
                  ? null
                  : lighten(uri.query, codec: combo.$1, res: combo.$2),
            )
            .toString());
      }
    }
    return out;
  }

  List<String> _candidateUrls(String url, {bool allowAlternate = true}) {
    final out = <String>[url];
    if (!allowAlternate || _p.isFile) return out;
    if (!_p.isLive) {
      // فيلم/ملف: الصيغة المفضلة من الإعدادات الأول لو ليها نسخة
      // بنفس الاسم (MP4 أنسب للأجهزة القديمة)، وبعدها الأصل وبدائل
      // أخف لو فشل (كودك/جودة).
      final pref = AppSettings.instance.streamFormat;
      final uri = Uri.tryParse(url);
      if (uri != null && pref != 'auto') {
        final path = uri.path;
        final dot = path.lastIndexOf('.');
        if (dot > path.lastIndexOf('/')) {
          final ext = path.substring(dot + 1).toLowerCase();
          if (ext != pref &&
              const ['mp4', 'mkv', 'avi', 'mov', 'ts', 'm3u8', 'm4v']
                  .contains(ext)) {
            final preferred =
                uri.replace(path: '${path.substring(0, dot)}.$pref').toString();
            if (preferred != url) {
              return <String>{
                preferred,
                url,
                ..._lighterAlternatives(url),
              }.toList();
            }
          }
        }
      }
      out.addAll(_lighterAlternatives(url));
      return out;
    }
    final uri = Uri.tryParse(url);
    if (uri == null) return out;
    final path = uri.path;
    final lower = path.toLowerCase();
    String? altPath;
    if (lower.endsWith('.ts')) {
      altPath = '${path.substring(0, path.length - 3)}.m3u8';
    } else if (lower.endsWith('.m3u8')) {
      altPath = '${path.substring(0, path.length - 5)}.ts';
    }
    final pref = AppSettings.instance.streamFormat;
    if (pref == 'mp4' && !lower.endsWith('.mp4')) {
      // لايف بصيغة MP4 المفضلة: تتجرب الأول لو السيرفر بيقدمها،
      // وبعدها الأصل والصيغة البديلة احتياطي.
      final dot = path.lastIndexOf('.');
      if (dot > path.lastIndexOf('/')) {
        final mp4 = uri.replace(path: '${path.substring(0, dot)}.mp4').toString();
        return <String>[
          mp4,
          url,
          if (altPath != null) uri.replace(path: altPath).toString(),
        ];
      }
    }
    if (altPath != null) {
      final alt = uri.replace(path: altPath).toString();
      final wantM3u8 = pref == 'm3u8';
      final wantTs = pref == 'ts';
      final urlIsM3u8 = lower.endsWith('.m3u8');
      if ((wantM3u8 && !urlIsM3u8) || (wantTs && urlIsM3u8)) {
        // الصيغة المفضلة في الإعدادات تتجرب الأول، والتانية احتياطي.
        return <String>[alt, url];
      }
      out.add(alt);
    }
    return out;
  }

  /// قراءة مستويات جودة HLS من الرابط (أو نسخته .m3u8 لو .ts).
  Future<List<HlsVariant>> _fetchVariants(String url) async {
    var target = url;
    if (!target.contains('.m3u8')) {
      final alt = _candidateUrls(target)
          .where((u) => u.toLowerCase().contains('.m3u8'))
          .toList();
      if (alt.isEmpty) return const <HlsVariant>[];
      target = alt.first;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4);
    try {
      final request = await client.getUrl(Uri.parse(target));
      request.followRedirects = true;
      request.headers.set(HttpHeaders.userAgentHeader,
          _kStreamHeaders['User-Agent']!);
      _p.headers.forEach((k, v) {
        try {
          request.headers.set(k, v);
        } catch (_) {}
      });
      final response =
          await request.close().timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return const <HlsVariant>[];
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 5));
      return parseHlsVariants(body, target);
    } catch (_) {
      return const <HlsVariant>[];
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _loadVariants() async {
    final session = _session;
    final variants = await _fetchVariants(_p.url);
    if (!mounted || session != _session || variants.length <= 1) return;
    setState(() => _variants = variants);
    // الجودة الافتراضية تتطبق مرة واحدة لكل قناة. على جهاز قديم
    // «تلقائي» معناها أقل جودة من الأول عشان ما يهنّجش، إلا لو
    // المستخدم مختار أعلى جودة بنفسه.
    var pref = AppSettings.instance.defaultQuality;
    if (pref == 'auto' && legacyDeviceActive) pref = 'lowest';
    if (!_qualityAutoApplied && pref != 'auto') {
      _qualityAutoApplied = true;
      final picked = pref == 'highest' ? variants.first : variants.last;
      if (mounted && session == _session) {
        setState(() => _qualityLabel = picked.label);
        // لو القناة بدأت خلاص ما نعيدش تشغيلها عشان الجودة: إعادة
        // البدء دي كانت سبب تحميل تاني وبطء. المشغل التكيفي بيظبط
        // الجودة لوحده، والاختيار اليدوي موجود في زرار الجودة.
        if (!_playingStarted) {
          final pos = _controller?.value.position;
          await _start(picked.url,
              seekTo: _p.isLive ? null : pos, allowAlternate: false);
        }
      }
    }
  }

  /// تشغيل مع إعادة محاولات متدرجة وصيغة بديلة، ورسالة الخطأ ما تظهرش
  /// غير بعد ما كل المحاولات تخلص.
  Future<void> _start(
    String url, {
    Duration? seekTo,
    bool allowAlternate = true,
    bool manual = false,
    bool quiet = false,
  }) async {
    final session = ++_session;
    _starting = true;
    if (manual) _reconnectRound = 0;
    _userPaused = false;
    _quietStart = quiet;
    if (mounted) {
      setState(() {
        // quiet = إعادة اتصال/نزول جودة والقناة كانت شغالة: ما نغطيش
        // الصورة بشاشة تحميل كاملة، آخر صورة بتفضل ظاهرة.
        _loading = !quiet;
        _buffering = true;
        _error = null;
        _errorDismissed = false;
        _statusDismissed = false;
        _statusPainted = false;
      });
    }
    _playingStarted = false;
    _errorHideTimer?.cancel();
    _lastProgressPosition = Duration.zero;
    _lastProgressAt = null;
    _startWatch
      ..reset()
      ..start();
    var candidates = _candidateUrls(url, allowAlternate: allowAlternate);
    // لو فحص الإشارة عارف إن البديلة سريعة والأصلية بطيئة/واقعة،
    // نبدأ بالسريعة على طول بدل ما نستنى فشل الأصلية الأول.
    if (_p.isLive && candidates.length > 1) {
      int rankOf(String u) =>
          signalRank(SignalChecker.instance.info(u)?.status ?? kSignalUnknown);
      final sorted = <String>[...candidates]
        ..sort((a, b) => rankOf(a).compareTo(rankOf(b)));
      if (rankOf(sorted.first) < rankOf(candidates.first)) {
        candidates = sorted;
      }
    }
    // جهاز قديم + بث HLS: نبدأ بأقل جودة على طول بدل ما نشغّل
    // التقيلة الأول وبعدين نبدّل، إلا لو مختار أعلى جودة بنفسه.
    if (allowAlternate &&
        legacyDeviceActive &&
        AppSettings.instance.defaultQuality != 'highest' &&
        url.toLowerCase().contains('.m3u8')) {
      // سباق قصير: لو مستويات الجودة وصلت بسرعة نبدأ بالأخف،
      // ولو اتأخرت نبدأ بالرابط الأصلي فورًا من غير انتظار.
      final variants = await _fetchVariants(url)
          .timeout(const Duration(milliseconds: 900),
              onTimeout: () => const <HlsVariant>[]);
      if (!mounted || session != _session) return;
      if (variants.length > 1) {
        _variants = variants;
        _qualityAutoApplied = true;
        _variantIndex = variants.length - 1;
        _qualityLabel = variants.last.label;
        candidates = <String>[
          variants.last.url,
          ...candidates.where((u) => u != variants.last.url),
        ];
      }
    }
    // بث مباشر: جولة بالترتيب وجولة بالعكس. فيلم/ملف: الأصل وبعده
    // البدائل الأخف مرة واحدة بس عشان ما نطوّلش على المستخدم.
    final attempts = <String>[
      ...candidates,
      if (_p.isLive && candidates.length > 1) ...candidates.reversed,
    ];
    final maxAttempts = _p.isFile ? 1 : attempts.length;
    for (var i = 0; i < maxAttempts; i++) {
      if (i > 0) {
        // وقفة متدرجة بين المحاولات من غير ما نزعج المستخدم.
        await Future<void>.delayed(
            Duration(milliseconds: i == 1 ? 150 : 600));
        if (!mounted || session != _session) return;
      }
      final ok = await _tryPlay(attempts[i], session,
          seekTo: seekTo, firstAttempt: i == 0);
      if (!mounted || session != _session) return;
      if (ok) {
        _starting = false;
        _startWatch.stop();
        SignalChecker.instance.mark(url,
            signalStatusForPlayback(_startWatch.elapsedMilliseconds),
            _startWatch.elapsedMilliseconds);
        _pipRetryTimer?.cancel();
        setState(() {
          _loading = false;
          _reconnecting = false;
        });
        _armHide();
        _saveLastChannel();
        _prefetchNeighbors(session);
        return;
      }
    }
    // آخر حل: لو البث فيه مستويات جودة ولسه ما جربناش أخف مستوى،
    // نجربه قبل رسالة الخطأ (ينفع الأجهزة القديمة والنت الضعيف).
    if (_variants.length > 1 &&
        !attempts.contains(_variants.last.url) &&
        await _tryPlay(_variants.last.url, session,
            seekTo: seekTo, firstAttempt: false)) {
      if (!mounted || session != _session) return;
      _starting = false;
      _startWatch.stop();
      SignalChecker.instance.mark(url,
          signalStatusForPlayback(_startWatch.elapsedMilliseconds),
          _startWatch.elapsedMilliseconds);
      _pipRetryTimer?.cancel();
      setState(() {
        _loading = false;
        _reconnecting = false;
        _variantIndex = _variants.length - 1;
        _qualityLabel = _variants.last.label;
      });
      _armHide();
      return;
    }
    if (!mounted || session != _session) return;
    _starting = false;
    SignalChecker.instance
        .mark(url, kSignalDead, _startWatch.elapsedMilliseconds);
    setState(() {
      _loading = false;
      _buffering = false;
      _reconnecting = false;
      _setError(_errorText(url));
    });
    _schedulePipSilentRetry();
  }

  Future<bool> _tryPlay(String url, int session,
      {Duration? seekTo, bool firstAttempt = true}) async {
    final old = _controller;
    final lower = url.toLowerCase();
    final controller = _p.isFile
        ? VideoPlayerController.file(
            File(_p.filePath),
            videoPlayerOptions: VideoPlayerOptions(
              mixWithOthers: false,
              allowBackgroundPlayback: true,
            ),
          )
        : VideoPlayerController.networkUrl(
            Uri.parse(url),
            httpHeaders: <String, String>{..._kStreamHeaders, ..._p.headers},
            formatHint: lower.contains('.m3u8')
                ? VideoFormat.hls
                : (lower.contains('.mpd') ? VideoFormat.dash : null),
            videoPlayerOptions: VideoPlayerOptions(
              mixWithOthers: false,
              allowBackgroundPlayback: true,
            ),
          );
    _controller = controller;
    _activeHasFrame = false;
    controller.addListener(_onTick);
    if (old != null && !identical(old, controller)) {
      // ما نمسحش المشغل القديم فورًا: آخر صورة منه بتفضل ظاهرة لحد
      // ما الجديد يجهز، فإعادة الاتصال ما تبقاش شاشة سودا وتحميل كامل.
      old.removeListener(_onTick);
      final stale = _prevController;
      _prevController = old;
      if (stale != null && !identical(stale, old)) {
        unawaited(stale.dispose().catchError((_) {}));
      }
    }
    try {
      // مهلة البدء: أطول شوية على جهاز قديم في أول محاولة (تحميل
      // MP4 تدريجي بطيء)، وأقصر للبدائل عشان الفشل يبان بسرعة.
      final initSeconds =
          startTimeoutSeconds(live: _p.isLive, first: firstAttempt);
      await controller
          .initialize()
          .timeout(Duration(seconds: initSeconds));
      if (!mounted || session != _session) {
        unawaited(controller.dispose().catchError((_) {}));
        return false;
      }
      if (controller.value.hasError) {
        _lastPlayError = controller.value.errorDescription;
        return false;
      }
      await controller.setLooping(false);
      await controller.setPlaybackSpeed(_speed);
      // استئناف الأفلام والحلقات من مكان ما وقف.
      Duration? target = seekTo;
      if (target == null && !_resumed && _p.resumeKey != null) {
        final prefs = await SharedPreferences.getInstance();
        final ms = prefs.getInt('resume_${_p.resumeKey}') ?? 0;
        final dur = controller.value.duration;
        if (ms > 10000 &&
            dur.inMilliseconds > 0 &&
            ms < dur.inMilliseconds - 15000) {
          target = Duration(milliseconds: ms);
        }
      }
      _resumed = true;
      if (target != null && target > Duration.zero) {
        await controller?.seekTo(target);
      }
      await controller.play();
      _playingStarted = true;
      _lastProgressPosition = controller.value.position;
      _lastProgressAt = DateTime.now();
      _bufferingSince = null;
      _stableSince = DateTime.now();
      // ما نمسحش المشغل القديم لسه: play() رجعت مش معناها أول صورة
      // وصلت، ومسحه هنا كان بيخلي الشاشة سودا أثناء إعادة الاتصال.
      // نوقّفه بس (صوته يقف وآخر صورة منه تفضل ظاهرة تحت الجديد)
      // ونتخلص منه في _onTick أول ما الجديد يعرض صورة فعلًا.
      final prev = _prevController;
      if (prev != null && !identical(prev, controller)) {
        unawaited(prev.pause().catchError((_) {}));
      }
      return true;
    } catch (e) {
      _lastPlayError = e.toString();
      controller.removeListener(_onTick);
      if (identical(_controller, controller)) {
        // المحاولة فشلت: نرجع للمشغل القديم بدل شاشة سودا.
        _controller = _prevController;
        _prevController = null;
        _activeHasFrame = _controller != null &&
            _controller!.value.isInitialized;
        _controller?.addListener(_onTick);
      }
      unawaited(controller.dispose().catchError((_) {}));
      return false;
    }
  }

  void _saveLastChannel() {
    if (!_p.isLive || _p.isFile || _p.url.isEmpty) return;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
            'last_channel',
            jsonEncode(<String, dynamic>{
              'name': _p.name,
              'url': _p.url,
              'subtitle': _p.subtitle,
              'poster': _p.poster,
              'group': _p.group,
              'headers': _p.headers,
            }));
      } catch (_) {}
    }());
  }

  /// تجهيز القناة اللي بعدها/قبلها: تسخين DNS/TLS بجلب أول البث
  /// وقفله فورًا، فالتبديل يبدأ أسرع من غير ما ناخد خط بث تاني.
  void _prefetchNeighbors(int session) {
    // التسخين المسبق بيقف على الأجهزة القديمة/الضعيفة مهما كان الإعداد.
    if (legacyDeviceActive ||
        !AppSettings.instance.fastZap ||
        !_hasQueue ||
        !_p.isLive) {
      return;
    }
    final targets = <Playable>{
      _queue[(_index + 1) % _queue.length],
      _queue[(_index - 1 + _queue.length) % _queue.length],
    };
    for (final t in targets) {
      if (t.url.isEmpty || t.isFile) continue;
      unawaited(() async {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 5);
        try {
          final uri = Uri.tryParse(t.url);
          if (uri == null || !uri.hasScheme) return;
          // HEAD بس: تسخين من غير حجز خط بث عند مقدم الاشتراك.
          final req = await client.headUrl(uri);
          req.followRedirects = true;
          req.headers.set(HttpHeaders.userAgentHeader,
              _kStreamHeaders['User-Agent']!);
          t.headers.forEach((k, v) {
            try { req.headers.set(k, v); } catch (_) {}
          });
          final resp =
              await req.close().timeout(const Duration(seconds: 6));
          await resp.drain<void>().timeout(const Duration(seconds: 4),
              onTimeout: () {});
        } catch (_) {
        } finally {
          client.close(force: true);
        }
      }());
    }
  }

  /// نزول درجة جودة عند التقطيع المتكرر. بيرجع true لو نزّل فعلًا.
  /// التقطيع المتكرر غالبًا معناه جودة أعلى من سرعة/ثبات النت أو
  /// مصدر البث نفسه، فجودة أقل بتثبّت التشغيل بدل إعادة التحميل.
  bool _dropQuality() {
    if (_variants.length <= 1 || _loading) return false;
    final last = _variants.length - 1;
    final target = _variantIndex < 0
        ? (_variants.length * 2 ~/ 3).clamp(1, last)
        : _variantIndex + 1;
    if (target > last || target == _variantIndex) return false;
    final picked = _variants[target];
    _variantIndex = target;
    _qualityAutoApplied = true;
    _qualityLabel = picked.label;
    _stallCount = 0;
    _stallWindowStart = null;
    _showToast(
        'البث بيقطع، نزلنا الجودة لـ ${picked.label} عشان يثبت 📶');
    final pos = _controller?.value.position;
    unawaited(_start(picked.url,
        seekTo: _p.isLive ? null : pos,
        allowAlternate: false,
        quiet: true));
    return true;
  }

  /// استئناف خفيف من نفس المشغل من غير إعادة تحميل كاملة:
  /// تشغيل تاني، وللايف قفزة لآخر البث المتاح.
  void _gentleResume() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    unawaited(() async {
      try {
        if (_p.isLive && c.value.duration > const Duration(seconds: 5)) {
          await c.seekTo(
              c.value.duration - const Duration(seconds: 2));
        }
        await c.play();
      } catch (_) {}
    }());
  }

  /// إعادة اتصال تلقائية لما البث يفصل أو يعلّق، بمحاولات متدرجة.
  void _scheduleReconnect() {
    if (!_p.isLive || _userPaused || _reconnecting || _loading || _starting) {
      return;
    }
    final set = AppSettings.instance;
    if (!set.autoReconnect || _reconnectRound >= set.reconnectAttempts) {
      if (mounted) {
        setState(() {
          _buffering = false;
          _setError(_errorText(_p.url));
        });
        _schedulePipSilentRetry();
      }
      return;
    }
    _reconnectRound++;
    _reconnecting = true;
    _bufferingSince ??= DateTime.now();
    if (mounted) {
      setState(() {
        _buffering = true;
        _error = null;
        // بطاقة حالة واضحة فوق آخر صورة، مش تنبيه صغير على شاشة سودا.
        if (!_inPip) _showControls = true;
      });
    }
    final delay = Duration(
        seconds: _reconnectRound <= 1
            ? 1
            : (_reconnectRound == 2
                ? 2
                : (_reconnectRound == 3 ? 4 : 8)));
    final session = _session;
    Future<void>.delayed(delay, () {
      if (!mounted || session != _session || _userPaused) {
        _reconnecting = false;
        return;
      }
      // تقطيع متكرر وفيه جودة أقل: نعيد الاتصال بيها على طول.
      if (_stallCount >= 2 && _dropQuality()) {
        _reconnecting = false;
        return;
      }
      _start(_p.url, quiet: _playingStarted);
    });
  }

  /// مراقبة التعليق: Buffering طويل أو خطأ = إعادة اتصال لوحدها.
  void _watch() {
    // تأكيد دوري إن الشاشة ما تطفيش والقناة شغالة.
    if (DateTime.now().difference(_lastWakelock).inSeconds >= 30) {
      _keepScreenOn();
    }
    final c = _controller;
    if (c == null || !mounted) return;
    // حتى لو فيه خطأ متسجل: لو الصورة ماشية نمسحه وما نعملش حاجة.
    _noteProgress(c);
    _noteProgress(_prevController, active: false);
    if (_loading || _error != null) return;
    if (!c.value.isInitialized) return;
    if (c.value.hasError && !_starting && !_playingNow(includePrev: false)) {
      _scheduleReconnect();
      return;
    }
    // ثبات طويل = نصفّر عدادات إعادة الاتصال والتقطيع.
    if (c.value.isPlaying && !c.value.isBuffering) {
      _stallCounted = false;
      _gentleTried = false;
      final since = _stableSince;
      if (since != null &&
          DateTime.now().difference(since).inSeconds >= 60) {
        _reconnectRound = 0;
        _stallCount = 0;
        _stallWindowStart = null;
      }
    }
    // كشف تجمّد الصورة حتى لو المشغل مش معلن Buffering:
    // الوقت واقف والمفروض شغال = تعليق.
    if (_p.isLive && !_userPaused && c.value.isPlaying) {
      if (c.value.position > _lastPosition) {
        _lastPosition = c.value.position;
        _positionFrozenSince = null;
      } else if (!c.value.isBuffering) {
        _positionFrozenSince ??= DateTime.now();
        if (DateTime.now().difference(_positionFrozenSince!).inSeconds >=
            8) {
          _positionFrozenSince = null;
          _bufferingSince ??= DateTime.now()
              .subtract(Duration(seconds: stallSeconds()));
        }
      }
    }
    if (_p.isLive &&
        !_userPaused &&
        (c.value.isBuffering || _bufferingSince != null) &&
        _bufferingSince != null) {
      final bufferingFor =
          DateTime.now().difference(_bufferingSince!).inSeconds;
      // نعدّ كل تعليق واضح مرة واحدة في نافذة ٣ دقايق.
      if (bufferingFor >= 4 && !_stallCounted) {
        _stallCounted = true;
        final now = DateTime.now();
        if (_stallWindowStart == null ||
            now.difference(_stallWindowStart!).inMinutes >= 3) {
          _stallWindowStart = now;
          _stallCount = 0;
        }
        _stallCount++;
        // تقطيع متكرر: نزول جودة فورًا بدل انتظار إعادة تحميل كاملة.
        if (_stallCount >= 2 && _dropQuality()) {
          _bufferingSince = null;
          return;
        }
      }
      if (bufferingFor >= 4 && !_gentleTried) {
        // توقف قصير: استئناف خفيف من نفس المشغل بدري، من غير ما
        // نصفّر عدّاد التعليق — لو ما نفعش إعادة الاتصال تيجي في معادها.
        _gentleTried = true;
        _gentleResume();
      }
      if (bufferingFor >= stallSeconds()) {
        _bufferingSince = null;
        _scheduleReconnect();
        return;
      }
      // إعادة رسم مرة واحدة بس لما كارت الحالة يستحق يظهر، مش كل
      // نبضة مراقبة — إعادة البناء المتكررة فوق الفيديو بتتعب ويندوز.
      if (mounted && bufferingFor >= 3 && !_statusPainted) {
        _statusPainted = true;
        setState(() {});
      }
    }
  }

  void _showToast(String text) {
    _toastTimer?.cancel();
    if (mounted) setState(() => _toast = text);
    _toastTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  /// التنقل للقناة اللي قبلها/بعدها من جوه المشغل من غير خروج للقائمة.
  void _switchChannel(int delta) {
    if (!_hasQueue) return;
    var next = (_index + delta) % _queue.length;
    if (next < 0) next += _queue.length;
    _switchToIndex(next);
  }

  void _switchToIndex(int i) {
    if (i < 0 || i >= _queue.length) return;
    _saveResume();
    _index = i;
    _current = _queue[_index];
    _variants = <HlsVariant>[];
    _qualityAutoApplied = false;
    _qualityLabel = switch (AppSettings.instance.defaultQuality) {
      'highest' => 'أعلى جودة دايمًا',
      'lowest' => 'أقل جودة (نت ضعيف)',
      _ => 'تلقائي (أعلى جودة)',
    };
    _resumed = false;
    _reconnectRound = 0;
    _reconnecting = false;
    _variantIndex = -1;
    _stallCount = 0;
    _stallWindowStart = null;
    _stallCounted = false;
    _gentleTried = false;
    _quietStart = false;
    _lastPosition = Duration.zero;
    _positionFrozenSince = null;
    final prevFrame = _prevController;
    _prevController = null;
    if (prevFrame != null) {
      unawaited(prevFrame.dispose().catchError((_) {}));
    }
    _showControls = true;
    _showToast('${_index + 1} • ${_p.name} 📺');
    // تنقل سلس: لو فيه صورة شغالة دلوقتي تفضل ظاهرة لحد ما القناة
    // الجديدة تعرض أول صورة، من غير كارت تحميل يقطع المشاهدة.
    _start(_p.url,
        quiet: _controller != null && _controller!.value.isInitialized);
    _loadVariants();
    if (!_panelOpen) _armHide();
  }

  String get _clockText {
    final n = DateTime.now();
    return '${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}';
  }

  void _openPanel() {
    if (!_p.isLive || !_hasQueue) return;
    _hideTimer?.cancel();
    setState(() {
      _panelOpen = true;
      _panelGroup = _p.group.isEmpty ? 'قنوات' : _p.group; // فولدر القناة الحالية مفتوح
      _panelQuery = '';
      _panelSearch.clear();
      _showControls = true;
    });
    _scrollPanelToCurrent();
  }

  void _closePanel() {
    setState(() => _panelOpen = false);
    _armHide();
  }

  void _scrollPanelToCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_panelScroll.hasClients) return;
      final rows = _panelFolderRows();
      final pos = rows.indexWhere((r) => r.$3?.$1 == _index);
      if (pos < 0) return;
      final target = (pos * 56.0 - 160).clamp(
          0.0, _panelScroll.position.maxScrollExtent);
      _panelScroll.jumpTo(target);
    });
  }

  /// مجموعات القنوات بترتيب ظهورها وعدد كل مجموعة.
  List<(String, int)>? _panelGroupsCache;
  List<(String, int)> _panelGroups() {
    final cached = _panelGroupsCache;
    if (cached != null) return cached;
    final counts = <String, int>{};
    for (final q in _queue) {
      final g = q.group.isEmpty ? 'قنوات' : q.group;
      counts[g] = (counts[g] ?? 0) + 1;
    }
    return _panelGroupsCache =
        counts.entries.map((e) => (e.key, e.value)).toList();
  }

  /// قنوات اللوحة الحالية: (ترتيبها في القائمة الكلية، القناة).
  List<(int, Playable)>? _panelEntriesCache;
  String _panelEntriesKey = '';
  List<(int, Playable)> _panelEntries() {
    final cacheKey = '$_panelGroup|${_panelQuery.trim().toLowerCase()}';
    final cached = _panelEntriesCache;
    if (cached != null && _panelEntriesKey == cacheKey) return cached;
    final q = _panelQuery.trim().toLowerCase();
    final out = <(int, Playable)>[];
    for (var i = 0; i < _queue.length; i++) {
      final item = _queue[i];
      final g = item.group.isEmpty ? 'قنوات' : item.group;
      if (q.isNotEmpty) {
        if (!item.name.toLowerCase().contains(q)) continue;
      } else if (_panelGroup != null && g != _panelGroup) {
        continue;
      }
      out.add((i, item));
    }
    _panelEntriesKey = cacheKey;
    return _panelEntriesCache = out;
  }

  /// صفوف لوحة الفولدرات: كل قسم فولدر تحت اللي قبله، والفولدر
  /// المفتوح قنواته تحته على طول. قائمة مسطحة افتراضية فالقوائم
  /// الضخمة ما تعلّقش. (اسم الفولدر، العدد، القناة أو null للفولدر)
  List<(String, int, (int, Playable)?)>? _panelRowsCache;
  String _panelRowsKey = '';
  List<(String, int, (int, Playable)?)> _panelFolderRows() {
    final key = '$_panelGroup|${_queue.length}';
    final cached = _panelRowsCache;
    if (cached != null && _panelRowsKey == key) return cached;
    final rows = <(String, int, (int, Playable)?)>[];
    for (final (name, count) in _panelGroups()) {
      rows.add((name, count, null));
      if (name == _panelGroup) {
        for (var i = 0; i < _queue.length; i++) {
          final g = _queue[i].group.isEmpty ? 'قنوات' : _queue[i].group;
          if (g == name) rows.add((name, count, (i, _queue[i])));
        }
      }
    }
    _panelRowsKey = key;
    return _panelRowsCache = rows;
  }

  void _saveResume() {
    final c = _controller;
    if (_p.resumeKey == null ||
        c == null ||
        !c.value.isInitialized ||
        c.value.position.inMilliseconds <= 5000) {
      return;
    }
    final pos = c.value.position.inMilliseconds;
    final dur = c.value.duration.inMilliseconds;
    final key = 'resume_${_p.resumeKey}';
    SharedPreferences.getInstance().then((prefs) {
      if (dur > 0 && pos > dur - 15000) {
        prefs.remove(key);
      } else {
        prefs.setInt(key, pos);
      }
    });
  }

  String _errorText(String url) {
    if (url.contains('example.com')) {
      return 'الرابط ده وهمي تجريبي (example.com) ومش رابط بث حقيقي.\nحط رابط قناتك الحقيقي من اشتراكك مكان الرابط الوهمي في ملف M3U.';
    }
    final lower = url.toLowerCase();
    final raw = (_lastPlayError ?? '').toLowerCase();
    final codecProblem = raw.contains('codec') ||
        raw.contains('decoder') ||
        raw.contains('mediacodec') ||
        raw.contains('format') ||
        raw.contains('unsupported') ||
        raw.contains('hevc') ||
        raw.contains('h265') ||
        raw.contains('av01') ||
        raw.contains('av1');
    final isMp4 = lower.contains('.mp4') || lower.contains('.m4v');
    if (isMp4 || codecProblem) {
      final hevcNote = DeviceProfile.current.hevc
          ? ''
          : '\nجهازك مش بيدعم HEVC/H.265، فأي ملف بالكودك ده مش هيشتغل عليه مهما كانت صيغته MP4.';
      return 'الملف ما اشتغلش على الجهاز ده. MP4 دي حاوية بس، واللي بيفرق الكودك اللي جواها: الأجهزة القديمة بتشتغل كويس مع H.264 + صوت AAC وبجودة 720p أو أقل، وبتتعب مع HEVC/H.265 وAV1 و10-bit و4K.$hevcNote\nجرّب نسخة أخف (720p H.264/AAC) أو بث HLS بجودة أقل، أو دوس «مشغل الجهاز» تحت.';
    }
    for (final ext in const ['.avi', '.mkv', '.mov', '.flac', '.wmv']) {
      if (lower.contains(ext)) {
        return 'الصيغة دي (${ext.substring(1).toUpperCase()}) ممكن ما تكونش مدعومة على جهازك، وجربنا نسخة MP4 بنفس الاسم لو موجودة.\nجرّب نسخة MP4 ‏(H.264/AAC) أو بث HLS، أو دوس «مشغل الجهاز» تحت.';
      }
    }
    if (_p.isLive) {
      return 'البث ما اشتغلش دلوقتي بعد كذا محاولة، وجربنا أخف جودة متاحة لو البث فيه مستويات. التقطيع المتكرر غالبًا سببه سرعة/ثبات النت أو مصدر البث نفسه، خصوصًا لو الجودة عالية. جرّب جودة أقل من زرار الجودة أو شبكة أثبت، واتأكد إن اشتراكك لسه ساري، وبعدين حاول تاني أو انقل لقناة تانية.';
    }
    return 'الملف ما اشتغلش دلوقتي. ممكن الصيغة مش مدعومة على الجهاز أو الرابط واقف. حاول تاني أو جرّب صيغة تانية.';
  }

  /// فتح الملف/الرابط بمشغل الجهاز نفسه (حل أخير للأجهزة القديمة
  /// اللي مشغلها الرسمي بيدعم كودك معين أحسن من المشغل الداخلي).
  Future<void> _openExternalPlayer() async {
    if (kIsWeb || !Platform.isAndroid) return;
    final target = _p.isFile ? _p.filePath : _p.url;
    if (target.isEmpty) return;
    final lower = target.toLowerCase();
    final mime = lower.contains('.mp4') || lower.contains('.m4v')
        ? 'video/mp4'
        : lower.contains('.mkv')
            ? 'video/x-matroska'
            : lower.contains('.m3u8')
                ? 'application/vnd.apple.mpegurl'
                : lower.contains('.mp3')
                    ? 'audio/mpeg'
                    : 'video/*';
    var ok = false;
    try {
      ok = await _kOpenFileChannel.invokeMethod<bool>('openExternal',
              <String, String>{'uri': target, 'mime': mime}) ??
          false;
    } catch (_) {}
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('ما لقيناش مشغل تاني على الجهاز يفتح الملف ده')));
    }
  }

  void _onTick() {
    final c = _controller;
    if (c == null) return;
    _noteProgress(c);
    _syncPipParams();
    // أول صورة حقيقية من المشغل الجديد: دلوقتي بس نشيل القديم اللي
    // كان عارض آخر صورة، ونعيد الرسم عشان الجديد يظهر مكانه.
    if (!_activeHasFrame &&
        c.value.isInitialized &&
        !c.value.hasError &&
        (c.value.position > Duration.zero ||
            (c.value.isPlaying && !c.value.isBuffering))) {
      _activeHasFrame = true;
      final prev = _prevController;
      _prevController = null;
      if (prev != null && !identical(prev, c)) {
        unawaited(prev.dispose().catchError((_) {}));
      }
      if (mounted) setState(() {});
    }
    // حالة الـBuffering والخطأ بتتحدث فورًا عشان الشاشة ما تبقاش سودا.
    final buffering = c.value.isInitialized && c.value.isBuffering;
    if (buffering && _bufferingSince == null) {
      _bufferingSince = DateTime.now();
      _stableSince = null;
    } else if (!buffering && _positionFrozenSince == null) {
      _bufferingSince = null;
      _statusPainted = false;
      if (c.value.isPlaying) _stableSince ??= DateTime.now();
    }
    if (c.value.hasError &&
        !_loading &&
        !_starting &&
        !_playingNow(includePrev: false)) {
      if (_p.isLive) {
        _scheduleReconnect();
      } else if (mounted && _error == null) {
        setState(() {
          _buffering = false;
          _setError(_errorText(_p.url));
        });
      }
    }
    if (mounted && buffering != _buffering && _error == null) {
      setState(() => _buffering = buffering);
    }
    if (!c.value.isInitialized) return;
    final nowUi = DateTime.now();
    if (mounted &&
        _showControls &&
        !_p.isLive &&
        nowUi.difference(_lastTickUi).inMilliseconds >= 1000) {
      _lastTickUi = nowUi;
      setState(() {});
    }
    // حفظ مكان الوقوف كل ٥ ثواني للأفلام والحلقات.
    if (_p.resumeKey != null && c.value.isPlaying) {
      final now = DateTime.now();
      if (now.difference(_lastResumeSave).inSeconds >= 5) {
        _lastResumeSave = now;
        _saveResume();
      }
    }
  }

  void _armHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showControls = false);
    });
  }


  // ----- ريموت الموبايل: المشغل هو الهدف الأساسي -----
  List<Playable> get _remoteQueue =>
      _queue.isEmpty ? <Playable>[_p] : _queue;

  @override
  Map<String, dynamic> remoteState() {
    final c = _controller;
    final vol = (c != null && c.value.isInitialized) ? c.value.volume : 1.0;
    return <String, dynamic>{
      'app': 'Smakovic TV',
      'inPlayer': true,
      'playing': c != null && c.value.isInitialized && c.value.isPlaying,
      'channel': _p.name,
      'group': _p.group,
      'volume': vol,
      'muted': vol == 0,
      'fullscreen': _fullscreen,
      'index': _index,
      'count': _remoteQueue.length,
    };
  }

  @override
  List<Map<String, dynamic>> remoteChannels(String query) {
    final q = query.trim().toLowerCase();
    final list = _remoteQueue;
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < list.length && out.length < 100; i++) {
      final it = list[i];
      if (q.isEmpty ||
          it.name.toLowerCase().contains(q) ||
          it.group.toLowerCase().contains(q)) {
        out.add(<String, dynamic>{
          'id': i,
          'name': it.name,
          'group': it.group,
          'current': i == _index,
        });
      }
    }
    return out;
  }

  @override
  Future<bool> remoteCommand(String cmd, Object? arg) async {
    if (!mounted) return false;
    final c = _controller;
    switch (cmd) {
      case 'next':
        _switchChannel(1);
        return _hasQueue;
      case 'prev':
        _switchChannel(-1);
        return _hasQueue;
      case 'select':
        final i = arg is num ? arg.toInt() : int.tryParse('$arg') ?? -1;
        if (i < 0 || i >= _remoteQueue.length) return false;
        if (_hasQueue) {
          _switchToIndex(i);
          return true;
        }
        return i == 0;
      case 'toggle':
        await _togglePlayPause();
        return true;
      case 'play':
        if (c != null && c.value.isInitialized && !c.value.isPlaying) {
          await _togglePlayPause();
        }
        return true;
      case 'pause':
        if (c != null && c.value.isInitialized && c.value.isPlaying) {
          await _togglePlayPause();
        }
        return true;
      case 'volUp':
      case 'volDown':
        if (c == null || !c.value.isInitialized) return false;
        final d = cmd == 'volUp' ? 0.1 : -0.1;
        await c.setVolume((c.value.volume + d).clamp(0.0, 1.0));
        if (mounted) setState(() {});
        _showToast('الصوت ${(c.value.volume * 100).round()}% 🔊');
        return true;
      case 'mute':
        if (c == null || !c.value.isInitialized) return false;
        if (c.value.volume == 0) {
          await c.setVolume(_preMuteVolume <= 0 ? 1.0 : _preMuteVolume);
        } else {
          _preMuteVolume = c.value.volume;
          await c.setVolume(0);
        }
        if (mounted) setState(() {});
        return true;
      case 'fullscreen':
        await _toggleFullscreen();
        return true;
      case 'back':
        Navigator.of(context).maybePop();
        return true;
      default:
        return false;
    }
  }

  Future<void> _togglePlayPause() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      _userPaused = true;
      await c.pause();
    } else {
      _userPaused = false;
      await c.play();
    }
    if (mounted) setState(() {});
    _syncPipParams(force: true);
    _armHide();
  }

  Future<void> _toggleFullscreen() async {
    _fullscreen = !_fullscreen;
    await SystemChrome.setEnabledSystemUIMode(
      _fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    if (mounted) setState(() {});
    _armHide();
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _armHide();
  }

  Future<void> _seekBy(int seconds) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    var target = c.value.position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (target > c.value.duration) target = c.value.duration;
    await c.seekTo(target);
    if (mounted) setState(() {});
    _armHide();
  }

  String _fmtDur(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  Future<void> _pickQuality() async {
    if (_variants.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'البث ده مستوى جودة واحد، والمشغل شغال بأعلى جودة متاحة منه')),
      );
      return;
    }
    final picked = await showModalBottomSheet<Object>(
      context: context,
      builder: (ctx) => sheetSafe(ctx, ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
        children: [
          const Text('جودة البث 🎚️',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
          ListTile(
            leading: const Icon(Icons.auto_awesome),
            title: const Text('تلقائي (أعلى جودة حسب النت)'),
            trailing: _qualityLabel.startsWith('تلقائي')
                ? const Icon(Icons.check, color: Color(0xFF22C55E))
                : null,
            onTap: () => Navigator.pop(ctx, 'auto'),
          ),
          for (final v in _variants)
            ListTile(
              leading: const Icon(Icons.hd),
              title: Text(v.label),
              trailing: _qualityLabel == v.label
                  ? const Icon(Icons.check, color: Color(0xFF22C55E))
                  : null,
              onTap: () => Navigator.pop(ctx, v),
            ),
        ],
      )),
    );
    if (!mounted || picked == null) return;
    final pos = _controller?.value.position;
    _qualityAutoApplied = true;
    if (picked == 'auto') {
      _variantIndex = -1;
      setState(() => _qualityLabel = 'تلقائي (أعلى جودة)');
      await _start(_p.url,
          seekTo: _p.isLive ? null : pos, manual: true, quiet: true);
    } else if (picked is HlsVariant) {
      _variantIndex = _variants.indexOf(picked);
      setState(() => _qualityLabel = picked.label);
      await _start(picked.url,
          seekTo: _p.isLive ? null : pos,
          allowAlternate: false,
          quiet: true);
    }
  }

  Future<void> _pickSpeed() async {
    final speeds = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    final picked = await showModalBottomSheet<double>(
      context: context,
      builder: (ctx) => sheetSafe(ctx, ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
        children: [
          const Text('سرعة التشغيل ⏩',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
          for (final s in speeds)
            ListTile(
              title: Text(s == 1.0 ? 'عادية 1x' : '${s}x'),
              trailing: _speed == s
                  ? const Icon(Icons.check, color: Color(0xFF22C55E))
                  : null,
              onTap: () => Navigator.pop(ctx, s),
            ),
        ],
      )),
    );
    if (picked == null || !mounted) return;
    setState(() => _speed = picked);
    await _controller?.setPlaybackSpeed(picked);
    _armHide();
  }

  void _tracksInfo() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('الصوت والترجمة 🔊'),
        content: const Text(
          'لو البث أو الملف فيه أكتر من مسار صوت أو ترجمة مدمجة، مشغل الجهاز بيختار المسار الافتراضي تلقائيًا.\n\n'
          'اختيار مسار معين يدويًا مش متاح في مشغل أندرويد الأساسي اللي البرنامج بيستخدمه، فلو الترجمة مش ظاهرة فهي غالبًا مش مدمجة في البث نفسه.',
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

  @override
  void dispose() {
    RemoteHub.instance.unregister(this);
    _session++;
    _hideTimer?.cancel();
    _watchdog?.cancel();
    _clockTimer?.cancel();
    _panelDebounce?.cancel();
    _panelSearch.dispose();
    _panelScroll.dispose();
    _toastTimer?.cancel();
    _pipRetryTimer?.cancel();
    _errorHideTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (!kIsWeb && Platform.isAndroid) {
      _kPipChannel.setMethodCallHandler(null);
      _kPipChannel.invokeMethod<void>('setPipParams', <String, dynamic>{
        'autoEnter': false,
        'playing': false,
        'aspectWidth': 16,
        'aspectHeight': 9,
      }).catchError((_) {});
    }
    WakelockPlus.disable().catchError((_) {});
    _saveResume();
    final c = _controller;
    c?.removeListener(_onTick);
    c?.dispose();
    _prevController?.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }


  /// خلفية المشغل: لوجو القناة (أو لوجو البرنامج) على تدرج غامق،
  /// بتفضل ورا الفيديو فمفيش شاشة سودا فاضية أبدًا: قبل أول صورة،
  /// وأثناء إعادة الاتصال، وفي أشرطة الصورة العريضة.
  Widget _playerBackdrop() {
    final poster = _p.poster;
    final hasPoster = poster != null &&
        (poster.startsWith('http://') || poster.startsWith('https://'));
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF17130C), Color(0xFF070604)],
            ),
          ),
        ),
        if (hasPoster)
          Image.network(
            poster,
            fit: BoxFit.contain,
            cacheWidth: 480,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          )
        else
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(36),
              child: Image.asset(
                'assets/logo.png',
                width: 190,
                height: 190,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.live_tv, size: 110, color: kGold),
              ),
            ),
          ),
        const DecoratedBox(
          decoration: BoxDecoration(color: Color(0x66000000)),
        ),
      ],
    );
  }

  Widget _videoSurface(VideoPlayerController c) {
    return Center(
      child: AspectRatio(
        aspectRatio:
            c.value.aspectRatio == 0 ? 16 / 9 : c.value.aspectRatio,
        child: VideoPlayer(c),
      ),
    );
  }

  /// بطاقة حالة التحميل/إعادة الاتصال: صغيرة على جنب فوق آخر صورة،
  /// ما تغطيش الشاشة، وليها زرار إغلاق واضح. والقناة شغالة فعلًا
  /// ما بتطلعش أصلًا (شرط العرض في build).
  Widget _statusCard() {
    final attempts = AppSettings.instance.reconnectAttempts;
    final title = _reconnecting
        ? 'بيعيد الاتصال… 📡'
        : (_playingStarted ? 'البث بيقطع… 📶' : 'بيحمّل القناة… 📺');
    final reason = _reconnecting
        ? 'البث وقف لحظيًا — غالبًا النت أو مصدر القناة مش ثابت. '
            'بنحاول نرجعه تلقائيًا'
            '${attempts > 0 ? ' (محاولة $_reconnectRound من $attempts)' : ''}.'
        : (_playingStarted
            ? 'غالبًا النت أو مصدر القناة مش ثابت، بنظبطه من غير إعادة تحميل.'
            : 'بنوصل بمصدر البث، لحظات والقناة تشتغل.');
    final mq = MediaQuery.of(context);
    return Positioned(
      right: 14,
      bottom: mq.viewPadding.bottom + 96,
      width: mq.size.width < 400 ? mq.size.width - 28 : 360,
      child: Material(
        color: Colors.black.withValues(alpha: 0.82),
        elevation: 10,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: kGold.withValues(alpha: 0.55)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.5, color: Color(0xFF22C55E)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w900)),
                  ),
                  IconButton(
                    tooltip: 'اقفل',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () =>
                        setState(() => _statusDismissed = true),
                  ),
                ],
              ),
              Text('${_p.name} — $reason',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () {
                      _reconnecting = true;
                      _start(_p.url,
                          manual: true, quiet: _playingStarted);
                    },
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('حاول دلوقتي'),
                  ),
                  if (_hasQueue)
                    FilledButton.tonalIcon(
                      onPressed: () => _switchChannel(1),
                      icon: const Icon(Icons.skip_next, size: 18),
                      label: const Text('القناة اللي بعدها'),
                    ),
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: const Text('خروج'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = _controller;
    // آخر صورة من المشغل القديم بتفضل تحت الجديد لحد ما الجديد يعرض
    // أول صورة فعلًا (_activeHasFrame)، فإعادة الاتصال ما تبقاش سودا.
    final prev = _prevController;
    final showPrev = prev != null &&
        prev.value.isInitialized &&
        !identical(prev, active);
    final showActive = active != null &&
        active.value.isInitialized &&
        (_activeHasFrame || !showPrev);
    final controller =
        (active != null && active.value.isInitialized)
            ? active
            : (prev ?? active);
    final ready = controller != null && controller.value.isInitialized;
    final duration = ready ? controller.value.duration : Duration.zero;
    final position = ready ? controller.value.position : Duration.zero;
    final isVod = !_p.isLive && duration > Duration.zero;
    final mq = MediaQuery.of(context);
    // شاشة ضيقة (طولي) أو قصيرة (عرضي): أزرار أصغر ومسافات أقل
    // عشان شريط التحكم ما يتقصش ولا يختفي ورا شريط تنقل التليفون.
    final compactControls = mq.size.width < 560 || mq.size.height < 430;
    final controlGap = compactControls ? 5.0 : 10.0;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final key = event.logicalKey;
          if (_panelOpen) {
            // اللوحة مفتوحة: الأسهم للتنقل فيها وEnter للاختيار،
            // وEsc/رجوع يقفلها من غير ما يخرج من القناة.
            if (key == LogicalKeyboardKey.escape ||
                key == LogicalKeyboardKey.goBack ||
                key == LogicalKeyboardKey.browserBack) {
              _closePanel();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.channelUp) {
              _switchChannel(1);
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.channelDown) {
              _switchChannel(-1);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          if (_p.isLive &&
              _hasQueue &&
              (key == LogicalKeyboardKey.keyL ||
                  key == LogicalKeyboardKey.contextMenu ||
                  key == LogicalKeyboardKey.tvContentsMenu)) {
            _openPanel();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowUp ||
              key == LogicalKeyboardKey.channelUp ||
              key == LogicalKeyboardKey.arrowRight) {
            if (isVod && key == LogicalKeyboardKey.arrowRight) {
              _seekBy(10);
            } else if (isVod && key == LogicalKeyboardKey.arrowUp) {
              final c = _controller;
              if (c != null && c.value.isInitialized) {
                c.setVolume((c.value.volume + 0.1).clamp(0.0, 1.0));
              }
            } else {
              _switchChannel(1);
            }
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowDown ||
              key == LogicalKeyboardKey.channelDown ||
              key == LogicalKeyboardKey.arrowLeft) {
            // في الأفلام الأسهم تقديم/تأخير وصوت، وفي القنوات تنقل.
            if (isVod && key == LogicalKeyboardKey.arrowLeft) {
              _seekBy(-10);
            } else if (isVod && key == LogicalKeyboardKey.arrowDown) {
              final c = _controller;
              if (c != null && c.value.isInitialized) {
                c.setVolume((c.value.volume - 0.1).clamp(0.0, 1.0));
              }
            } else {
              _switchChannel(-1);
            }
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.space ||
              key == LogicalKeyboardKey.keyK ||
              key == LogicalKeyboardKey.mediaPlayPause) {
            _togglePlayPause();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.keyF ||
              key == LogicalKeyboardKey.f11) {
            _toggleFullscreen();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.escape) {
            if (_fullscreen) {
              _toggleFullscreen();
            } else {
              Navigator.pop(context);
            }
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.keyP) {
            _enterPip();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.keyM) {
            final c = _controller;
            if (c != null && c.value.isInitialized) {
              c.setVolume(c.value.volume == 0 ? 1 : 0);
              if (mounted) setState(() {});
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: MouseRegion(
        onHover: (_) {
          if (!_showControls && mounted) {
            setState(() => _showControls = true);
            _armHide();
          } else if (DateTime.now().difference(_lastHoverArm).inSeconds >=
              2) {
            // ويندوز بيبعت أحداث حركة كتير جدًا؛ إعادة ضبط المؤقت مع
            // كل حدث شغل على الفاضي فوق الفيديو.
            _lastHoverArm = DateTime.now();
            _armHide();
          }
        },
        child: GestureDetector(
        onTap: _toggleControls,
        onHorizontalDragEnd: (details) {
          if (!_hasQueue) return;
          final v = details.primaryVelocity ?? 0;
          if (v < -300) {
            _switchChannel(1); // سحب شمال = القناة اللي بعدها
          } else if (v > 300) {
            _switchChannel(-1); // سحب يمين = القناة اللي قبلها
          }
        },
        onDoubleTapDown: (details) {
          if (!isVod) return;
          final width = MediaQuery.of(context).size.width;
          // في RTL: اليمين تقديم والشمال تأخير.
          _seekBy(details.globalPosition.dx > width / 2 ? 10 : -10);
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_inPip)
              const ColoredBox(color: Colors.black)
            else
              _playerBackdrop(),
            if (showPrev) RepaintBoundary(child: _videoSurface(prev!)),
            if (showActive)
              RepaintBoundary(child: _videoSurface(active!)),
            if (!_inPip)
              Positioned(
              top: mq.viewPadding.top + 86,
              right: 14,
              child: _LogoWatermark(
                  size: compactControls ? 44 : 58, opacity: 0.38),
              ),
            if ((_reconnecting ||
                    (_loading && !_quietStart) ||
                    (_buffering &&
                        _bufferingSince != null &&
                        DateTime.now()
                                .difference(_bufferingSince!)
                                .inSeconds >=
                            3)) &&
                _error == null &&
                !_statusDismissed &&
                !_actuallyPlaying &&
                !_inPip)
              _statusCard(),
            if (_toast != null && !_inPip)
              Positioned(
                top: mq.viewPadding.top + 72,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Text(
                      _toast!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
              ),
            if (_error != null &&
                !_errorDismissed &&
                !_actuallyPlaying &&
                !_inPip)
              Positioned(
                right: 14,
                bottom: mq.viewPadding.bottom + 96,
                width: mq.size.width < 400 ? mq.size.width - 28 : 360,
                child: Material(
                  color: Colors.black.withValues(alpha: 0.85),
                  elevation: 10,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border:
                          Border.all(color: kGold.withValues(alpha: 0.55)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.error_outline,
                                size: 22, color: kGoldLight),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text('البث ما اشتغلش',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w900)),
                            ),
                            IconButton(
                              tooltip: 'اقفل',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close, size: 20),
                              onPressed: _dismissErrorCard,
                            ),
                          ],
                        ),
                        Text(_error!,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(color: Colors.white70)),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: () =>
                                  _start(_p.url, manual: true),
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('حاول تاني'),
                            ),
                            if (!kIsWeb && Platform.isAndroid)
                              FilledButton.tonalIcon(
                                onPressed: _openExternalPlayer,
                                icon: const Icon(Icons.open_in_new,
                                    size: 18),
                                label: const Text('مشغل الجهاز'),
                              ),
                            if (_hasQueue)
                              FilledButton.tonalIcon(
                                onPressed: () => _switchChannel(1),
                                icon: const Icon(Icons.skip_next,
                                    size: 18),
                                label: const Text('القناة اللي بعدها'),
                              ),
                            FilledButton.tonalIcon(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.arrow_back,
                                  size: 18),
                              label: const Text('خروج'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_showControls && !_inPip)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  minimum: const EdgeInsets.only(top: 10),
                  child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 6, 16, 14),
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
                            Text(_p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900)),
                            Text(_p.subtitle,
                                style:
                                    const TextStyle(color: Colors.white70)),
                          ],
                        ),
                      ),
                      if (_p.isLive && _hasQueue)
                        IconButton.filledTonal(
                          tooltip: 'المجموعات والقنوات (L)',
                          icon: const Icon(Icons.format_list_bulleted),
                          onPressed: _openPanel,
                        ),
                      const SizedBox(width: 8),
                      Text(_clockText,
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w800)),
                      const SizedBox(width: 8),
                      if (_p.isLive)
                        const Chip(
                          label: Text('LIVE 🔴'),
                          backgroundColor: Color(0xFF7F1D1D),
                        ),
                    ],
                  ),
                  ),
                ),
              ),
            if (_showControls && !_inPip && (ready || _hasQueue))
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  top: false,
                  // يرفع الأزرار فوق شريط تنقل التليفون دايمًا،
                  // حتى لو مفيش inset (حد أدنى ١٨).
                  minimum: const EdgeInsets.only(bottom: 18),
                  child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isVod)
                        Row(
                          children: [
                            Text(_fmtDur(position),
                                style:
                                    const TextStyle(color: Colors.white70)),
                            Expanded(
                              child: Slider(
                                value: position.inMilliseconds
                                    .clamp(0, duration.inMilliseconds)
                                    .toDouble(),
                                max: duration.inMilliseconds.toDouble(),
                                onChanged: (v) async {
                                  await controller?.seekTo(
                                      Duration(milliseconds: v.toInt()));
                                  if (mounted) setState(() {});
                                },
                              ),
                            ),
                            Text(_fmtDur(duration),
                                style:
                                    const TextStyle(color: Colors.white70)),
                          ],
                        ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isVod)
                            IconButton.filledTonal(
                              iconSize: compactControls ? 22 : 26,
                              tooltip: 'تأخير ١٠ ثواني',
                              icon: const Icon(Icons.replay_10),
                              onPressed: () => _seekBy(-10),
                            ),
                          SizedBox(width: controlGap),
                          if (_hasQueue)
                            IconButton.filledTonal(
                              iconSize: compactControls ? 24 : 28,
                              tooltip: 'القناة اللي قبلها',
                              icon: const Icon(Icons.skip_previous),
                              onPressed: () => _switchChannel(-1),
                            ),
                          SizedBox(width: controlGap),
                          IconButton.filled(
                            iconSize: compactControls ? 28 : 34,
                            icon: Icon(ready && controller.value.isPlaying
                                ? Icons.pause
                                : Icons.play_arrow),
                            onPressed: !ready
                                ? null
                                : () async {
                                    if (controller.value.isPlaying) {
                                      _userPaused = true;
                                      await controller.pause();
                                    } else {
                                      _userPaused = false;
                                      await controller.play();
                                    }
                                    if (mounted) setState(() {});
                                    _armHide();
                                  },
                          ),
                          SizedBox(width: controlGap),
                          if (_hasQueue)
                            IconButton.filledTonal(
                              iconSize: compactControls ? 24 : 28,
                              tooltip: 'القناة اللي بعدها',
                              icon: const Icon(Icons.skip_next),
                              onPressed: () => _switchChannel(1),
                            ),
                          SizedBox(width: controlGap),
                          if (isVod)
                            IconButton.filledTonal(
                              iconSize: compactControls ? 22 : 26,
                              tooltip: 'تقديم ١٠ ثواني',
                              icon: const Icon(Icons.forward_10),
                              onPressed: () => _seekBy(10),
                            ),
                          SizedBox(width: controlGap),
                          if (_p.isLive && _hasQueue) ...[
                            IconButton.filledTonal(
                              iconSize: compactControls ? 20 : 24,
                              tooltip: 'المجموعات والقنوات',
                              icon: const Icon(Icons.format_list_bulleted),
                              onPressed: _openPanel,
                            ),
                            SizedBox(width: controlGap),
                          ],
                          IconButton.filledTonal(
                            iconSize: compactControls ? 20 : 24,
                            tooltip: 'إعادة تحميل',
                            icon: const Icon(Icons.refresh),
                            onPressed: () => _start(_p.url, manual: true),
                          ),
                          SizedBox(width: controlGap),
                          IconButton.filledTonal(
                            iconSize: compactControls ? 20 : 24,
                            tooltip: 'كتم الصوت',
                            icon: Icon(ready && controller.value.volume == 0
                                ? Icons.volume_off
                                : Icons.volume_up),
                            onPressed: !ready
                                ? null
                                : () async {
                                    await controller.setVolume(
                                        controller.value.volume == 0
                                            ? 1
                                            : 0);
                              if (mounted) setState(() {});
                              _armHide();
                            },
                          ),
                          SizedBox(width: controlGap),
                          IconButton.filledTonal(
                            iconSize: compactControls ? 20 : 24,
                            tooltip: 'الجودة',
                            icon: const Icon(Icons.hd),
                            onPressed: _pickQuality,
                          ),
                          SizedBox(width: controlGap),
                          IconButton.filledTonal(
                            iconSize: compactControls ? 20 : 24,
                            tooltip: 'السرعة',
                            icon: const Icon(Icons.speed),
                            onPressed: _pickSpeed,
                          ),
                          SizedBox(width: controlGap),
                          IconButton.filledTonal(
                            iconSize: compactControls ? 20 : 24,
                            tooltip: 'الصوت والترجمة',
                            icon: const Icon(Icons.subtitles),
                            onPressed: _tracksInfo,
                          ),
                          SizedBox(width: controlGap),
                          if (!kIsWeb && Platform.isAndroid) ...[
                            IconButton.filledTonal(
                              iconSize: compactControls ? 20 : 24,
                              tooltip: 'صورة داخل صورة (P)',
                              icon: const Icon(
                                  Icons.picture_in_picture_alt),
                              onPressed: _enterPip,
                            ),
                            SizedBox(width: controlGap),
                          ],
                          IconButton.filledTonal(
                            iconSize: compactControls ? 20 : 24,
                            tooltip: 'ملء الشاشة (F)',
                            icon: Icon(_fullscreen
                                ? Icons.fullscreen_exit
                                : Icons.fullscreen),
                            onPressed: _toggleFullscreen,
                          ),
                        ],
                        ),
                      ),
                    ],
                  ),
                  ),
                ),
              ),
            if (!_inPip) _buildPanel(context),
          ],
        ),
        ),
        ),
      ),
    );
  }
  /// لوحة Groups الجانبية المنزلقة فوق القناة الشغالة، زي الصورة:
  /// مجموعات بعدد قنواتها، وقنوات المجموعة في نفس اللوحة، وبحث وساعة.
  /// اختيار قناة يبدّل البث واللوحة تفضل مفتوحة لحد ما يقفلها بنفسه.
  Widget _buildPanel(BuildContext context) {
    final mq = MediaQuery.of(context);
    final panelWidth = mq.size.width < 520
        ? mq.size.width * 0.88
        : (mq.size.width < 900 ? 400.0 : 440.0);
    final searching = _panelQuery.trim().isNotEmpty;
    final showGroups = !searching; // فولدرات الأقسام تحت بعضها دايمًا
    final groups = _panelGroups();
    final entries = showGroups ? const <(int, Playable)>[] : _panelEntries();
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
      top: 0,
      bottom: 0,
      left: _panelOpen ? 0 : -panelWidth - 24,
      width: panelWidth,
      child: GestureDetector(
        onTap: () {},
        onHorizontalDragEnd: (_) {},
        onDoubleTapDown: (_) {},
        child: Material(
          color: const Color(0xE6082F3D),
          elevation: 18,
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 4),
                  child: Row(
                    children: [
                      const Icon(Icons.format_list_bulleted,
                          color: Color(0xFF22D3EE)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          showGroups
                              ? 'Groups • المجموعات'
                              : (searching
                                  ? 'نتائج البحث 🔎'
                                  : (_panelGroup ?? 'القنوات')),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w900),
                        ),
                      ),
                      Text(_clockText,
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w800)),
                      IconButton(
                        tooltip: 'اقفل اللوحة',
                        icon: const Icon(Icons.close),
                        onPressed: _closePanel,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  child: TextField(
                    controller: _panelSearch,
                    onChanged: (v) {
                      _panelDebounce?.cancel();
                      _panelDebounce =
                          Timer(const Duration(milliseconds: 160), () {
                        if (mounted) setState(() => _panelQuery = v);
                      });
                    },
                    decoration: InputDecoration(
                      hintText: 'دوّر على قناة…',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: searching
                          ? IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _panelSearch.clear();
                                setState(() => _panelQuery = '');
                              },
                            )
                          : null,
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white10,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                if (!showGroups)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: () => setState(() {
                          _panelGroup = null;
                          _panelQuery = '';
                          _panelSearch.clear();
                        }),
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('Groups • فولدرات الأقسام'),
                      ),
                    ),
                  ),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 14),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '▶ ${_p.name}'
                    '${_p.group.isEmpty ? '' : ' • ${_p.group}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Color(0xFF22D3EE),
                        fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Builder(builder: (context) {
                    // فولدرات تحت بعضها، أو نتائج البحث.
                    final rows = showGroups
                        ? _panelFolderRows()
                        : _panelEntries()
                            .map((e) => ('', 0, e as (int, Playable)?))
                            .toList();
                    if (rows.isEmpty) {
                      return const Center(
                          child: Text('مفيش قنوات مطابقة',
                              style: TextStyle(color: Colors.white60)));
                    }
                    return ListView.builder(
                      controller: _panelScroll,
                      itemExtent: 56,
                      itemCount: rows.length,
                      itemBuilder: (context, i) {
                        final (groupName, count, entry) = rows[i];
                        if (entry == null) {
                          final open = groupName == _panelGroup;
                          final current =
                              groupName == (_p.group.isEmpty ? 'قنوات' : _p.group);
                          return ListTile(
                            selected: current,
                            selectedTileColor: const Color(0xFF0E7490),
                            leading: Icon(
                                open ? Icons.folder_open : Icons.folder,
                                color: const Color(0xFFF3D27A)),
                            title: Text('$groupName - ($count)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontWeight: current
                                        ? FontWeight.w900
                                        : FontWeight.w700)),
                            subtitle: Text(open ? 'مفتوح • دوس يقفل' : 'دوس يفتح القنوات',
                                style: const TextStyle(
                                    color: Colors.white54, fontSize: 11)),
                            trailing: Icon(
                                open ? Icons.expand_less : Icons.expand_more,
                                size: 22),
                            onTap: () => setState(
                                () => _panelGroup = open ? null : groupName),
                          );
                        }
                        final (idx, item) = entry;
                        final current = idx == _index;
                        return ListTile(
                          autofocus: current,
                          selected: current,
                          selectedTileColor: const Color(0xFF0E7490),
                          leading: SizedBox(
                            width: 52,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (current)
                                  const Icon(Icons.play_arrow, size: 20),
                                Expanded(
                                  child: Text('${idx + 1}',
                                      style: const TextStyle(
                                          color: Colors.white54, fontSize: 12)),
                                ),
                              ],
                            ),
                          ),
                          title: Text(item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontWeight: current
                                      ? FontWeight.w900
                                      : FontWeight.w600)),
                          subtitle: searching && item.group.isNotEmpty
                              ? Text(item.group,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Colors.white54, fontSize: 11))
                              : null,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SignalBars(
                                  url: item.url,
                                  headers: item.headers,
                                  compact: true),
                              const SizedBox(width: 6),
                              if (item.poster == null || item.poster!.isEmpty)
                                const Icon(Icons.live_tv,
                                    color: Colors.white38)
                              else
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.network(
                                    item.poster!,
                                    width: 44,
                                    height: 34,
                                    fit: BoxFit.contain,
                                    cacheWidth: legacyCacheWidth(120),
                                    errorBuilder: (_, __, ___) => const Icon(
                                        Icons.live_tv,
                                        color: Colors.white38),
                                  ),
                                ),
                            ],
                          ),
                          onTap: () {
                            if (!current) _switchToIndex(idx);
                          },
                        );
                      },
                    );
                  }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

}


class M3uImportResult {
  final int count;
  // ملف القائمة المضغوط المؤقت الجاهز يتنقل لمكان الحفظ الدائم.
  final String tempPath;
  final String source;
  final bool delete;
  final String epgUrl;
  final String sourceUrl;
  final String name;
  const M3uImportResult({
    this.count = 0,
    this.tempPath = '',
    required this.source,
    this.delete = false,
    this.epgUrl = '',
    this.sourceUrl = '',
    this.name = '',
  });
}

/// صفحة «قائمتي M3U»: المستخدم يلصق ملف M3U بتاع اشتراكه أو يحط رابطه.
/// القائمة بتتحفظ على الجهاز بس، ومفيش أي روابط جاهزة من البرنامج.
class M3uImportPage extends StatefulWidget {
  final int currentCount;
  final String? currentSource;
  final String? currentAt;
  final String? currentUrl;
  final String initialName;
  const M3uImportPage({
    super.key,
    required this.currentCount,
    this.currentSource,
    this.currentAt,
    this.currentUrl,
    this.initialName = '',
  });
  @override
  State<M3uImportPage> createState() => _M3uImportPageState();
}

class _M3uImportPageState extends State<M3uImportPage> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _paste = TextEditingController();
  final TextEditingController _name = TextEditingController();

  @override
  void initState() {
    super.initState();
    _name.text = widget.initialName;
  }
  bool _loading = false;
  String? _error;
  String? _progress;
  PlaylistCancelToken? _cancelToken;
  DateTime _lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void dispose() {
    _url.dispose();
    _paste.dispose();
    _name.dispose();
    super.dispose();
  }

  void _onProgress(int bytes, int channels) {
    if (!mounted) return;
    final now = DateTime.now();
    if (now.difference(_lastProgressAt).inMilliseconds < 250) return;
    _lastProgressAt = now;
    final mb = bytes > 0
        ? ' • ${(bytes / (1024 * 1024)).toStringAsFixed(1)} ميجا وصلت'
        : '';
    setState(() => _progress = 'بيجيب القائمة… لقينا $channels قناة$mb');
  }

  void _popResult(M3uFetchResult fetched, String sourceUrl) {
    if (!mounted) return;
    Navigator.of(context).pop(
      M3uImportResult(
        count: fetched.count,
        tempPath: fetched.tempPath,
        source: fetched.source,
        epgUrl: fetched.epgUrl,
        sourceUrl: sourceUrl,
        name: _name.text.trim(),
      ),
    );
  }

  Future<void> _finishText(String text, String source) async {
    if (isHlsStreamText(text)) {
      // محتوى بث M3U8 ملصوق/من ملف: من غير الرابط الأصلي مش هيشتغل،
      // لأن روابط الجودات جواه نسبية.
      setState(() {
        _loading = false;
        _progress = null;
        _error =
            'ده محتوى بث M3U8 لقناة واحدة، مش قائمة. حط رابط الـ .m3u8 نفسه في خانة الرابط فوق وهيتحفظ كقناة باسمها.';
      });
      return;
    }
    try {
      _cancelToken = PlaylistCancelToken();
      final fetched = await parseM3uLinesToTemp(
        Stream<String>.fromIterable(const LineSplitter().convert(text)),
        source: source,
        onProgress: _onProgress,
        cancelToken: _cancelToken,
      );
      _popResult(fetched, '');
    } on PlaylistFetchException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _progress = null;
        _error = e.message;
      });
    }
  }

  Future<void> _importFromUrl([String? given]) async {
    final urlText = normalizePlaylistUrl(given ?? _url.text);
    final uri = Uri.tryParse(urlText);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      setState(() => _error =
          'حط رابط صح بيبدأ بـ http أو https، زي رابط get.php بتاع اشتراكك أو رابط .m3u8');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _progress = 'بيتصل بالسيرفر…';
    });
    _cancelToken = PlaylistCancelToken();
    try {
      final fetched = await fetchM3uFromUrl(
        urlText,
        preferredName: _name.text.trim(),
        onProgress: _onProgress,
        cancelToken: _cancelToken,
      );
      _popResult(fetched, urlText);
    } on PlaylistFetchException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _progress = null;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _progress = null;
        _error =
            'ما قدرناش نجيب القائمة من الرابط ده. اتأكد إن الرابط شغال وإن النت واصل، أو الصق محتوى الملف تحت.';
      });
    }
  }

  void _importFromPaste() {
    final text = _paste.text.trim();
    // لو اللي اتلصق رابط واحد (M3U أو M3U8) بنجيبه زي خانة الرابط.
    if (!text.contains('\n') &&
        (text.contains('://') || text.toLowerCase().contains('get.php'))) {
      _importFromUrl(text);
      return;
    }
    if (text.isEmpty) {
      setState(() => _error = 'الصق محتوى ملف M3U الأول');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _progress = 'بيحلل القائمة…';
    });
    _finishText(text, 'ملف ملصوق');
  }

  Future<void> _importFromFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['m3u', 'm3u8', 'txt'],
        // من غير تحميل الملف كله في الذاكرة: بنقراه Streaming.
        withData: false,
      );
      final file = result?.files.single;
      if (file == null) return;
      setState(() {
        _loading = true;
        _error = null;
        _progress = 'بيقرا الملف…';
      });
      final M3uFetchResult fetched;
      if (file.path != null) {
        var bytes = 0;
        final lines = File(file.path!)
            .openRead()
            .map((chunk) {
              bytes += chunk.length;
              return chunk;
            })
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter());
        _cancelToken = PlaylistCancelToken();
        fetched = await parseM3uLinesToTemp(
          lines,
          source: 'ملف ${file.name}',
          onProgress: _onProgress,
          bytesSoFar: () => bytes,
          cancelToken: _cancelToken,
        );
      } else if (file.bytes != null) {
        final text = utf8.decode(file.bytes!, allowMalformed: true);
        await _finishText(text, 'ملف ${file.name}');
        return;
      } else {
        throw const FormatException('no file data');
      }
      if (fetched.isHlsStream) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _progress = null;
          _error =
              'ده ملف بث M3U8 لقناة واحدة، مش قائمة. حط رابط الـ .m3u8 نفسه في خانة الرابط فوق وهيتحفظ كقناة باسمها.';
        });
        return;
      }
      _popResult(fetched, '');
    } on PlaylistFetchException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _progress = null;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _progress = null;
        _error = 'ما قدرناش نقرا الملف ده. اتأكد إنه ملف M3U وحاول تاني.';
      });
    }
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
        source: '',
        delete: true,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kLuxBg,
        title: Text(widget.initialName.isEmpty
            ? 'قائمة M3U / M3U8 جديدة 📂'
            : 'تعديل ${widget.initialName} 📂'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'ضيف قائمة القنوات بتاعتك انت (اشتراكك الشخصي) M3U أو رابط بث M3U8، واشتغل بيها جوه البرنامج بنفس المميزات. بتتحفظ على جهازك بس، وتقدر تضيف كذا واحدة بأسماء مختلفة.',
            style: TextStyle(color: Colors.white70, height: 1.5),
          ),
          if (widget.currentCount > 0) ...[
            const SizedBox(height: 12),
            Card(
              color: kLuxSurface,
              child: ListTile(
                leading: const Icon(Icons.folder_open,
                    color: Color(0xFF22C55E)),
                title: Text(
                    '${widget.initialName.isEmpty ? 'قائمتك الحالية' : widget.initialName}: ${widget.currentCount} قناة'),
                subtitle: Text(
                  '${widget.currentSource ?? ''}'
                  '${widget.currentAt == null ? '' : ' • اتضافت ${widget.currentAt}'}'
                  '\nأي استيراد جديد هيستبدل محتوى القائمة دي بس.',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if ((widget.currentUrl ?? '').isNotEmpty)
                      IconButton(
                        tooltip: 'تحديث القائمة من الرابط',
                        icon: const Icon(Icons.refresh,
                            color: Color(0xFF22C55E)),
                        onPressed: _loading
                            ? null
                            : () => _importFromUrl(widget.currentUrl),
                      ),
                    IconButton(
                  tooltip: 'حذف قائمتي',
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  onPressed: _loading ? null : _confirmDelete,
                    ),
                  ],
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
          if (_loading) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(
              color: Color(0xFF22C55E),
              backgroundColor: kLuxSurface,
            ),
            const SizedBox(height: 8),
            Text(
              _progress ?? 'بيجيب القائمة…',
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () {
                _cancelToken?.cancel();
                setState(() => _progress = 'بيتلغي الاستيراد…');
              },
              icon: const Icon(Icons.close),
              label: const Text('إلغاء الاستيراد'),
            ),
          ],
          const SizedBox(height: 20),
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: 'اسم القائمة (زي: اشتراك البيت)',
              prefixIcon: const Icon(Icons.label_outline),
              filled: true,
              fillColor: kLuxSurface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Text('١) رابط M3U أو M3U8 بتاع اشتراكك',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 8),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              hintText: 'http://…/get.php?username=… أو https://…/channel.m3u8',
              filled: true,
              fillColor: kLuxSurface,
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
            label: const Text('هات القائمة / القناة من الرابط'),
          ),
          const SizedBox(height: 24),
          const Text('٢) أو الصق محتوى ملف M3U كله هنا (أو رابط واحد)',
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
              fillColor: kLuxSurface,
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
          const SizedBox(height: 24),
          const Text('٣) أو اختار ملف M3U/M3U8 من جهازك',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: _loading ? null : _importFromFile,
            icon: const Icon(Icons.folder_open),
            label: const Text('اختار ملف M3U/M3U8 📂'),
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


/// إدارة قوائم M3U المتعددة: تبديل وتعديل وحذف وإضافة، كل قائمة باسمها.
/// بترجع true لو حصل أي تغيير عشان الشاشة اللي فتحتها تحدّث نفسها.
class M3uListsPage extends StatefulWidget {
  const M3uListsPage({super.key});
  @override
  State<M3uListsPage> createState() => _M3uListsPageState();
}

class _M3uListsPageState extends State<M3uListsPage> {
  List<M3uListEntry> _lists = <M3uListEntry>[];
  String? _activeId;
  bool _loading = true;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final lists = await loadM3uLists();
    final activeId = await activeM3uListId();
    if (!mounted) return;
    setState(() {
      _lists = lists;
      _activeId = activeId ??
          (lists.isEmpty ? null : lists.first.id);
      _loading = false;
    });
  }

  String _fmtAt(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}/${two(dt.month)}/${two(dt.day)}';
  }

  Future<void> _activate(M3uListEntry entry) async {
    await saveM3uLists(_lists, entry.id);
    if (!mounted) return;
    setState(() {
      _activeId = entry.id;
      _changed = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('القائمة الشغالة دلوقتي: ${entry.name} ✅')),
    );
  }

  Future<void> _addOrEdit([M3uListEntry? existing]) async {
    final result = await Navigator.of(context).push<M3uImportResult>(
      MaterialPageRoute(
        builder: (_) => M3uImportPage(
          currentCount:
              existing == null ? 0 : existing.channelCount,
          currentSource: existing?.source,
          currentAt: existing == null ? null : _fmtAt(existing.atMs),
          currentUrl: existing?.sourceUrl,
          initialName: existing?.name ?? '',
        ),
      ),
    );
    if (result == null || !mounted) return;
    if (result.delete) {
      if (existing != null) await _delete(existing, confirm: false);
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = M3uListEntry(
      id: existing?.id ?? _newEntryId(),
      name: result.name.isNotEmpty
          ? result.name
          : (existing?.name ?? 'قائمتي ${_lists.length + 1}'),
      source: result.source,
      atMs: now,
      epgUrl: result.epgUrl,
      sourceUrl: result.sourceUrl,
      count: result.count,
      fileName: existing?.fileName ?? '',
      pendingTempPath: result.tempPath,
    );
    final lists = <M3uListEntry>[
      for (final e in _lists)
        if (e.id != entry.id) e,
      entry,
    ];
    // القائمة الجديدة/المعدلة بتبقى هي الشغالة على طول.
    await saveM3uLists(lists, entry.id);
    if (!mounted) return;
    setState(() {
      _lists = lists;
      _activeId = entry.id;
      _changed = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(
              'اتحفظت ${entry.name} ✅ ${result.count} قناة/محتوى')),
    );
  }

  Future<void> _rename(M3uListEntry entry) async {
    final ctl = TextEditingController(text: entry.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اسم القائمة ✏️'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'اسم القائمة'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('احفظ')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final lists = _lists
        .map((e) => e.id == entry.id
            ? e.copyWith(name: name)
            : e)
        .toList();
    await saveM3uLists(lists, _activeId);
    if (!mounted) return;
    setState(() {
      _lists = lists;
      _changed = true;
    });
  }

  Future<void> _delete(M3uListEntry entry, {bool confirm = true}) async {
    if (confirm) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('حذف ${entry.name}؟'),
          content: const Text(
              'هيتمسح محتوى القائمة دي من الجهاز بس. باقي القوائم مش هتتأثر.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('لأ')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('امسح')),
          ],
        ),
      );
      if (ok != true) return;
    }
    final lists = _lists.where((e) => e.id != entry.id).toList();
    final activeId = _activeId == entry.id
        ? (lists.isEmpty ? null : lists.first.id)
        : _activeId;
    await saveM3uLists(lists, activeId);
    if (!mounted) return;
    setState(() {
      _lists = lists;
      _activeId = activeId;
      _changed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: kLuxBg,
          title: const Text('قوائم M3U / M3U8 بتاعتي 📂'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(_changed),
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _addOrEdit(),
          icon: const Icon(Icons.add),
          label: const Text('قائمة جديدة'),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _lists.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'لسه مفيش قوائم M3U/M3U8 📂\nدوس «قائمة جديدة» وضيف قائمة اشتراكك أو رابط M3U8، وتقدر تضيف كذا واحدة بأسماء مختلفة وتبدّل بينهم.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, height: 1.6),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
                    itemCount: _lists.length,
                    itemBuilder: (context, i) {
                      final e = _lists[i];
                      final active = e.id == _activeId;
                      return Card(
                        color: active
                            ? const Color(0xFF14532D)
                            : kLuxSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                              color: active
                                  ? const Color(0xFF22C55E)
                                  : Colors.white12),
                        ),
                        child: ListTile(
                          leading: Icon(
                              active
                                  ? Icons.check_circle
                                  : Icons.folder_open,
                              color: const Color(0xFF22C55E),
                              size: 30),
                          title: Text(e.name,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w900)),
                          subtitle: Text(
                            '${active ? 'شغالة دلوقتي ✅ • ' : ''}'
                            '${e.channelCount} قناة/محتوى'
                            '${e.source.isEmpty ? '' : ' • ${e.source}'}'
                            '${e.atMs > 0 ? ' • ${_fmtAt(e.atMs)}' : ''}',
                          ),
                          trailing: PopupMenuButton<String>(
                            tooltip: 'خيارات القائمة',
                            onSelected: (v) {
                              if (v == 'activate') _activate(e);
                              if (v == 'edit') _addOrEdit(e);
                              if (v == 'rename') _rename(e);
                              if (v == 'delete') _delete(e);
                            },
                            itemBuilder: (_) => <PopupMenuEntry<String>>[
                              if (!active)
                                const PopupMenuItem<String>(
                                    value: 'activate',
                                    child: Text('▶️ شغّل القائمة دي')),
                              const PopupMenuItem<String>(
                                  value: 'edit',
                                  child: Text('🔄 تعديل/تحديث المحتوى')),
                              const PopupMenuItem<String>(
                                  value: 'rename',
                                  child: Text('✏️ تغيير الاسم')),
                              const PopupMenuItem<String>(
                                  value: 'delete',
                                  child: Text('🗑️ حذف القائمة')),
                            ],
                          ),
                          onTap: active ? null : () => _activate(e),
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}


// ============================================================
// IPTV باشتراك المستخدم نفسه (Xtream Codes) + مركز ميديا
// مفيش أي سيرفر أو حساب جاهز في الكود. المستخدم يدخل بيانات
// اشتراكه بنفسه، وبتتحفظ على جهازه بس (shared_preferences).
// ============================================================

const String _kXtServerKey = 'xt_server';
const String _kXtUserKey = 'xt_user';
const String _kXtPassKey = 'xt_pass';
const String _kXtProfileKey = 'xt_profile';
const String _kXtProfilesKey = 'xt_profiles';
const String _kKidsPinKey = 'kids_pin';
const String _kKidsOnKey = 'kids_on';
const String _kMediaRecentKey = 'media_recent_links';

/// أي حاجة قابلة للتشغيل في المشغل الموحد.
class Playable {
  final String name;
  final String url;
  final String subtitle;
  final bool isLive;
  final String? resumeKey; // للأفلام والحلقات: استئناف من مكان ما وقف
  final String? poster;
  // قائمة القنوات للتنقل جوه المشغل (قبلها/بعدها) وترتيب القناة الحالية فيها.
  final List<Playable> playlist;
  final int index;
  final Map<String, String> headers;
  final String group; // مجموعة القناة للوحة الجانبية Groups
  const Playable({
    required this.name,
    required this.url,
    this.subtitle = '',
    this.isLive = true,
    this.resumeKey,
    this.poster,
    this.playlist = const <Playable>[],
    this.index = 0,
    this.headers = const <String, String>{},
    this.group = '',
  });
  bool get isFile => url.startsWith('/') || url.startsWith('file://');
  String get filePath => url.startsWith('file://') ? url.substring(7) : url;
  factory Playable.fromChannel(
    Channel ch, {
    List<Playable> playlist = const <Playable>[],
    int index = 0,
  }) =>
      Playable(
        name: ch.name,
        url: ch.stream ?? '',
        subtitle: ch.isUser
            ? 'من قائمتك M3U 📂 • ${ch.category}'
            : 'بث رسمي مباشر • نايل سات ${ch.freq}',
        isLive: ch.kind == 'live',
        resumeKey: ch.kind == 'live'
            ? null
            : 'm3u_${(ch.stream ?? '').hashCode}',
        poster: ch.logo,
        playlist: playlist,
        index: index,
        headers: ch.headers,
        group: ch.category,
      );
}

/// مستوى جودة في بث HLS (من ملف master m3u8).
class HlsVariant {
  final String label;
  final String url;
  final int bandwidth;
  const HlsVariant(this.label, this.url, this.bandwidth);
}

/// قراءة مستويات الجودة من ملف HLS الرئيسي. روابط نسبية بتتحل
/// على رابط الملف نفسه. لو مفيش مستويات بترجع قائمة فاضية.
List<HlsVariant> parseHlsVariants(String text, String baseUrl) {
  final out = <HlsVariant>[];
  final base = Uri.tryParse(baseUrl);
  int? pendingBandwidth;
  String? pendingResolution;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.startsWith('#EXT-X-STREAM-INF')) {
      final bw = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      final res = RegExp(r'RESOLUTION=([0-9xX]+)').firstMatch(line);
      pendingBandwidth = bw == null ? null : int.tryParse(bw.group(1)!);
      pendingResolution = res?.group(1);
      continue;
    }
    if (line.isEmpty || line.startsWith('#')) continue;
    if (pendingBandwidth == null && pendingResolution == null) continue;
    final uri = Uri.tryParse(line);
    if (uri == null) continue;
    final resolved =
        uri.hasScheme ? line : (base?.resolve(line).toString() ?? line);
    final height = pendingResolution?.split(RegExp('[xX]')).last;
    final mbps = pendingBandwidth == null
        ? ''
        : ' • ${(pendingBandwidth / 1000000).toStringAsFixed(1)} Mbps';
    out.add(HlsVariant(
      height == null || height.isEmpty ? 'جودة$mbps' : '${height}p$mbps',
      resolved,
      pendingBandwidth ?? 0,
    ));
    pendingBandwidth = null;
    pendingResolution = null;
  }
  out.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
  return out;
}

class XtreamCreds {
  final String server;
  final String user;
  final String pass;
  const XtreamCreds(this.server, this.user, this.pass);

  /// تظبيط رابط السيرفر اللي المستخدم كتبه بأي شكل شائع.
  static String normalizeServer(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return s;
    if (!s.contains('://')) s = 'http://$s';
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty) return s;
    var path = uri.path;
    for (final suffix in const [
      '/player_api.php',
      '/get.php',
      '/xmltv.php',
    ]) {
      if (path.toLowerCase().endsWith(suffix)) {
        path = path.substring(0, path.length - suffix.length);
      }
    }
    if (path.endsWith('/')) path = path.substring(0, path.length - 1);
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port$path';
  }
}

// ---------- حسابات Xtream وقوائم M3U متعددة (على الجهاز بس) ----------
const String _kXtAccountsKey = 'xt_accounts_v2';
const String _kXtActiveAccountKey = 'xt_active_account';
const String _kM3uListsKey = 'm3u_lists_v2';
const String _kM3uActiveListKey = 'm3u_active_list';

String _newEntryId() =>
    DateTime.now().microsecondsSinceEpoch.toString();

class XtreamAccount {
  final String id;
  final String name;
  final String server;
  final String user;
  final String pass;
  final String? expiry;
  const XtreamAccount({
    required this.id,
    required this.name,
    required this.server,
    required this.user,
    required this.pass,
    this.expiry,
  });
  XtreamCreds get creds => XtreamCreds(server, user, pass);
  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id, 'name': name, 'server': server,
        'user': user, 'pass': pass, 'expiry': expiry,
      };
  static XtreamAccount? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final server = (raw['server'] ?? '').toString();
    final user = (raw['user'] ?? '').toString();
    final pass = (raw['pass'] ?? '').toString();
    if (server.isEmpty || user.isEmpty || pass.isEmpty) return null;
    return XtreamAccount(
      id: (raw['id'] ?? _newEntryId()).toString(),
      name: (raw['name'] ?? 'حسابي').toString(),
      server: server, user: user, pass: pass,
      expiry: raw['expiry']?.toString(),
    );
  }
}

/// كل حسابات Xtream المحفوظة. الحساب القديم الوحيد بيترحّل تلقائيًا
/// أول مرة من غير ما المستخدم يعيد إدخاله.
Future<List<XtreamAccount>> loadXtreamAccounts() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_kXtAccountsKey);
  if (raw != null && raw.isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map(XtreamAccount.fromJson)
            .whereType<XtreamAccount>()
            .toList();
      }
    } catch (_) {}
  }
  final server = prefs.getString(_kXtServerKey) ?? '';
  final user = prefs.getString(_kXtUserKey) ?? '';
  final pass = prefs.getString(_kXtPassKey) ?? '';
  if (server.isEmpty || user.isEmpty || pass.isEmpty) {
    return <XtreamAccount>[];
  }
  final migrated = XtreamAccount(
      id: _newEntryId(), name: 'حسابي ١',
      server: server, user: user, pass: pass);
  await saveXtreamAccounts(<XtreamAccount>[migrated], migrated.id);
  return <XtreamAccount>[migrated];
}

Future<String?> activeXtreamAccountId() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(_kXtActiveAccountKey);
}

Future<void> saveXtreamAccounts(
    List<XtreamAccount> accounts, String? activeId) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
      _kXtAccountsKey, jsonEncode(accounts.map((a) => a.toJson()).toList()));
  XtreamAccount? active;
  for (final a in accounts) {
    if (a.id == activeId) active = a;
  }
  active ??= accounts.isEmpty ? null : accounts.first;
  if (active == null) {
    await prefs.remove(_kXtActiveAccountKey);
    await prefs.remove(_kXtServerKey);
    await prefs.remove(_kXtUserKey);
    await prefs.remove(_kXtPassKey);
  } else {
    await prefs.setString(_kXtActiveAccountKey, active.id);
    // مراية للمفاتيح القديمة عشان أي كود قديم يفضل شغال.
    await prefs.setString(_kXtServerKey, active.server);
    await prefs.setString(_kXtUserKey, active.user);
    await prefs.setString(_kXtPassKey, active.pass);
  }
}

class M3uListEntry {
  final String id;
  final String name;
  // نص قديم (قبل الحفظ في ملفات): بيترحّل لملف مضغوط أول حفظ
  // ومش بيتحفظ في SharedPreferences تاني.
  final String text;
  final String source;
  final int atMs;
  final String epgUrl;
  final String sourceUrl;
  final int count;
  // اسم ملف القائمة المضغوط على الجهاز (من غير مسار).
  final String fileName;
  // ملف مؤقت لسه هيتنقل لمكان الحفظ الدائم عند saveM3uLists.
  final String pendingTempPath;
  const M3uListEntry({
    required this.id,
    required this.name,
    this.text = '',
    required this.source,
    required this.atMs,
    this.epgUrl = '',
    this.sourceUrl = '',
    this.count = 0,
    this.fileName = '',
    this.pendingTempPath = '',
  });
  int get channelCount =>
      count > 0 ? count : (text.isEmpty ? 0 : parseM3u(text).length);
  M3uListEntry copyWith({
    String? name,
    String? text,
    String? source,
    int? atMs,
    String? epgUrl,
    String? sourceUrl,
    int? count,
    String? fileName,
    String? pendingTempPath,
  }) =>
      M3uListEntry(
        id: id,
        name: name ?? this.name,
        text: text ?? this.text,
        source: source ?? this.source,
        atMs: atMs ?? this.atMs,
        epgUrl: epgUrl ?? this.epgUrl,
        sourceUrl: sourceUrl ?? this.sourceUrl,
        count: count ?? this.count,
        fileName: fileName ?? this.fileName,
        pendingTempPath: pendingTempPath ?? this.pendingTempPath,
      );
  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id, 'name': name, 'source': source,
        'atMs': atMs, 'epgUrl': epgUrl, 'sourceUrl': sourceUrl,
        'count': channelCount, 'fileName': fileName,
      };
  static M3uListEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final text = (raw['text'] ?? '').toString();
    final fileName = (raw['fileName'] ?? '').toString();
    if (text.isEmpty && fileName.isEmpty) return null;
    return M3uListEntry(
      id: (raw['id'] ?? _newEntryId()).toString(),
      name: (raw['name'] ?? 'قائمتي').toString(),
      text: text,
      source: (raw['source'] ?? '').toString(),
      atMs: (raw['atMs'] as num?)?.toInt() ?? 0,
      epgUrl: (raw['epgUrl'] ?? '').toString(),
      sourceUrl: (raw['sourceUrl'] ?? '').toString(),
      count: (raw['count'] as num?)?.toInt() ?? 0,
      fileName: fileName,
    );
  }
}

/// مجلد ملفات قوائم M3U المضغوطة على الجهاز.
Future<Directory> _m3uDir() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory('${docs.path}/smakovic_tv_m3u');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<File> _m3uEntryFile(M3uListEntry entry) async {
  final dir = await _m3uDir();
  final safe = entry.fileName.split('/').last.split('\\').last;
  return File('${dir.path}/$safe');
}

final Map<String, Future<List<Channel>>> _m3uChannelsCache =
    <String, Future<List<Channel>>>{};

/// قنوات قائمة محفوظة: بتتقرأ Streaming من الملف المضغوط سطر بسطر
/// من غير تهنيج، وبتتخزن في الذاكرة طول الجلسة.
Future<List<Channel>> loadM3uChannels(
  M3uListEntry entry, {
  M3uProgressCallback? onProgress,
}) {
  final key = '${entry.id}|${entry.atMs}|${entry.fileName}';
  return _m3uChannelsCache.putIfAbsent(key, () async {
    if (entry.text.isNotEmpty) return parseM3u(entry.text);
    if (entry.fileName.isEmpty) return <Channel>[];
    final file = await _m3uEntryFile(entry);
    if (!await file.exists()) return <Channel>[];
    final parser = M3uStreamParser();
    var lineNo = 0;
    final lines = file
        .openRead()
        .transform(gzip.decoder)
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    await for (final line in lines) {
      lineNo++;
      parser.addLine(line);
      if (lineNo % 5000 == 0) {
        onProgress?.call(0, parser.count);
        await Future<void>.delayed(Duration.zero);
      }
    }
    onProgress?.call(0, parser.count);
    return parser.channels;
  });
}

/// كل قوائم M3U المحفوظة بأسمائها (بيانات وصفية بس؛ المحتوى في
/// ملفات مضغوطة). القوائم القديمة المحفوظة كنص بتترحّل لملفات
/// تلقائيًا أول مرة من غير ما المستخدم يعيد إدخالها.
Future<List<M3uListEntry>> loadM3uLists() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_kM3uListsKey);
  if (raw != null && raw.isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final lists = decoded
            .map(M3uListEntry.fromJson)
            .whereType<M3uListEntry>()
            .toList();
        if (lists.any((e) => e.text.isNotEmpty)) {
          // ترحيل النصوص القديمة لملفات مضغوطة.
          return saveM3uLists(lists, await activeM3uListId());
        }
        return lists;
      }
    } catch (_) {}
  }
  final text = prefs.getString(_kUserM3uKey) ?? '';
  if (text.isEmpty) return <M3uListEntry>[];
  final migrated = M3uListEntry(
    id: _newEntryId(),
    name: 'قائمتي ١',
    text: text,
    source: prefs.getString(_kUserM3uSourceKey) ?? '',
    atMs: prefs.getInt(_kUserM3uAtKey) ?? 0,
    epgUrl: prefs.getString(_kUserM3uEpgKey) ?? '',
    sourceUrl: prefs.getString(_kUserM3uUrlKey) ?? '',
    count: parseM3u(text).length,
  );
  return saveM3uLists(<M3uListEntry>[migrated], migrated.id);
}

Future<String?> activeM3uListId() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(_kM3uActiveListKey);
}

Future<M3uListEntry?> activeM3uList() async {
  final lists = await loadM3uLists();
  if (lists.isEmpty) return null;
  final id = await activeM3uListId();
  for (final e in lists) {
    if (e.id == id) return e;
  }
  return lists.first;
}

Future<void> _writeTextGzip(File file, String text) async {
  final fileSink = file.openWrite();
  final gzipSink = gzip.encoder.startChunkedConversion(fileSink);
  final buf = StringBuffer();
  for (final line in const LineSplitter().convert(text)) {
    buf.writeln(line);
    if (buf.length >= 65536) {
      gzipSink.add(utf8.encode(buf.toString()));
      buf.clear();
    }
  }
  if (buf.isNotEmpty) gzipSink.add(utf8.encode(buf.toString()));
  gzipSink.close();
  await fileSink.done;
}

/// حفظ القوائم: المحتوى في ملفات مضغوطة على الجهاز والبيانات
/// الوصفية بس في SharedPreferences. حذف قائمة بيمسح ملفها.
/// بترجع القوائم بعد التطبيع (من غير نصوص/ملفات مؤقتة).
Future<List<M3uListEntry>> saveM3uLists(
    List<M3uListEntry> lists, String? activeId) async {
  final prefs = await SharedPreferences.getInstance();
  // ملفات القوائم اللي كانت محفوظة قبل كده، عشان نمسح اللي اتشال.
  final oldFiles = <String>{};
  try {
    final rawOld = prefs.getString(_kM3uListsKey);
    if (rawOld != null && rawOld.isNotEmpty) {
      final decoded = jsonDecode(rawOld);
      if (decoded is List) {
        for (final e in decoded) {
          if (e is Map && (e['fileName'] ?? '').toString().isNotEmpty) {
            oldFiles.add(e['fileName'].toString());
          }
        }
      }
    }
  } catch (_) {}

  final dir = await _m3uDir();
  final normalized = <M3uListEntry>[];
  for (final entry in lists) {
    var e = entry;
    final fileName = e.fileName.isNotEmpty ? e.fileName : '${e.id}.m3u.gz';
    final dest = File('${dir.path}/$fileName');
    if (e.pendingTempPath.isNotEmpty) {
      final temp = File(e.pendingTempPath);
      if (await temp.exists()) {
        await temp.openRead().pipe(dest.openWrite());
        try {
          await temp.delete();
        } catch (_) {}
      }
      e = e.copyWith(text: '', fileName: fileName, pendingTempPath: '');
    } else if (e.text.isNotEmpty) {
      await _writeTextGzip(dest, e.text);
      e = e.copyWith(text: '', fileName: fileName);
    } else {
      e = e.copyWith(fileName: fileName);
    }
    normalized.add(e);
  }

  await prefs.setString(_kM3uListsKey,
      jsonEncode(normalized.map((e) => e.toJson()).toList()));
  M3uListEntry? active;
  for (final e in normalized) {
    if (e.id == activeId) active = e;
  }
  active ??= normalized.isEmpty ? null : normalized.first;
  if (active == null) {
    await prefs.remove(_kM3uActiveListKey);
  } else {
    await prefs.setString(_kM3uActiveListKey, active.id);
  }
  // النص الكبير بقى في ملفات مضغوطة بس.
  await prefs.remove(_kUserM3uKey);

  // مسح ملفات القوائم المحذوفة/المستبدلة.
  final referenced = normalized.map((e) => e.fileName).toSet();
  for (final name in oldFiles.difference(referenced)) {
    try {
      final f = File('${dir.path}/${name.split('/').last}');
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
  _m3uChannelsCache.clear();
  _m3uCatalogCache.clear();
  return normalized;
}

class XtreamCategory {
  final String id;
  final String name;
  const XtreamCategory(this.id, this.name);
}

class XtreamItem {
  final String id;
  final String name;
  final String image;
  final String categoryId;
  final String type; // live | movie | series | episode | media
  final String ext;
  final String rating;
  final String plot;
  final String duration;
  final String directUrl; // للحلقات وروابط الميديا المباشرة وM3U
  final String epgId; // tvg-id من M3U لدليل البرامج
  final Map<String, String> headers;
  final String groupName;
  const XtreamItem({
    required this.id,
    required this.name,
    this.image = '',
    this.categoryId = '',
    required this.type,
    this.ext = '',
    this.rating = '',
    this.plot = '',
    this.duration = '',
    this.directUrl = '',
    this.epgId = '',
    this.headers = const <String, String>{},
    this.groupName = '',
  });
  String get favKey => '$type|$id|$name';
  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'image': image,
        'categoryId': categoryId,
        'type': type,
        'ext': ext,
        'rating': rating,
        'plot': plot,
        'duration': duration,
        'directUrl': directUrl,
        'epgId': epgId,
        'headers': headers,
        'groupName': groupName,
      };
  static XtreamItem fromJson(Map<String, dynamic> m) => XtreamItem(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        image: (m['image'] ?? '').toString(),
        categoryId: (m['categoryId'] ?? '').toString(),
        type: (m['type'] ?? 'live').toString(),
        ext: (m['ext'] ?? '').toString(),
        rating: (m['rating'] ?? '').toString(),
        plot: (m['plot'] ?? '').toString(),
        duration: (m['duration'] ?? '').toString(),
        directUrl: (m['directUrl'] ?? '').toString(),
        epgId: (m['epgId'] ?? '').toString(),
        headers: m['headers'] is Map
            ? (m['headers'] as Map).map(
                (k, v) => MapEntry(k.toString(), v.toString()))
            : const <String, String>{},
        groupName: (m['groupName'] ?? '').toString(),
      );
}

extension XtreamItemGroup on XtreamItem {
  XtreamItem withGroup(String g) => XtreamItem(
        id: id, name: name, image: image, categoryId: categoryId,
        type: type, ext: ext, rating: rating, plot: plot,
        duration: duration, directUrl: directUrl, epgId: epgId,
        headers: headers, groupName: g,
      );
}

class EpgEntry {
  final String title;
  final DateTime? start;
  final DateTime? end;
  final String desc;
  const EpgEntry(this.title, this.start, this.end, this.desc);
  bool get isNow {
    final now = DateTime.now();
    return start != null &&
        end != null &&
        !now.isBefore(start!) &&
        now.isBefore(end!);
  }

  double get progress {
    if (start == null || end == null) return 0;
    final total = end!.difference(start!).inSeconds;
    if (total <= 0) return 0;
    final done = DateTime.now().difference(start!).inSeconds;
    return (done / total).clamp(0.0, 1.0);
  }
}


/// تحويل محتوى M3U لعناصر كتالوج تظهر في شاشات القنوات/الأفلام/
/// المسلسلات زي Xtream بالظبط (أقسامها من group-title).
final Map<String, Future<(List<XtreamCategory>, List<XtreamItem>)>>
    _m3uCatalogCache =
    <String, Future<(List<XtreamCategory>, List<XtreamItem>)>>{};

Future<(List<XtreamCategory>, List<XtreamItem>)> loadM3uCatalog(
    String type) async {
  try {
    final active = await activeM3uList();
    if (active == null) return (<XtreamCategory>[], <XtreamItem>[]);
    // كاش لكل نوع: التحويل الضخم ما يتعادش مع كل فتح تبويب.
    final key = '${active.id}|${active.atMs}|$type';
    return _m3uCatalogCache.putIfAbsent(key, () async {
    final channels = (await loadM3uChannels(active))
        .where((c) => c.kind == type)
        .toList();
    final cats = <String, XtreamCategory>{};
    final items = <XtreamItem>[];
    var converted = 0;
    for (final c in channels) {
      if (++converted % 8000 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      final catId = 'm3u:${c.category}';
      cats.putIfAbsent(catId, () => XtreamCategory(catId, '📂 ${c.category}'));
      items.add(XtreamItem(
        id: 'm3u_${(c.stream ?? '').hashCode}',
        name: c.name,
        image: c.logo ?? '',
        categoryId: catId,
        type: type,
        plot: 'من قائمتك M3U 📂 • ${c.category}',
        directUrl: c.stream ?? '',
        epgId: c.tvgId,
        headers: c.headers,
        groupName: c.category,
      ));
    }
    return (cats.values.toList(), items);
    });
  } catch (_) {
    return (<XtreamCategory>[], <XtreamItem>[]);
  }
}

final Map<String, Future<String>> _xmltvCache = <String, Future<String>>{};

/// دليل برامج M3U من رابط XMLTV اللي في ملف القائمة (x-tvg-url)،
/// بنفس tvg-id بتاع القناة. بيتحفظ في الذاكرة طول الجلسة.
Future<List<EpgEntry>> m3uEpg(String tvgId) async {
  if (tvgId.isEmpty) return <EpgEntry>[];
  try {
    final active = await activeM3uList();
    final url = active?.epgUrl ?? '';
    if (url.isEmpty) return <EpgEntry>[];
    final body = await _xmltvCache.putIfAbsent(url, () async {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set(HttpHeaders.userAgentHeader, _kStreamHeaders['User-Agent']!);
        final res = await req.close().timeout(const Duration(seconds: 45));
        if (res.statusCode != 200) throw HttpException('${res.statusCode}');
        final bytes = await res
            .fold<List<int>>(<int>[], (a, b) => a..addAll(b))
            .timeout(const Duration(seconds: 60));
        return utf8.decode(bytes, allowMalformed: true);
      } finally {
        client.close(force: true);
      }
    });
    // دليل XMLTV ممكن يكون ضخم: التحليل في isolate عشان الواجهة
    // ما تعلّقش.
    if (body.length > 200000) {
      return compute(_parseXmltvArgs,
          <String, String>{'xml': body, 'id': tvgId});
    }
    return parseXmltv(body, tvgId);
  } catch (_) {
    return <EpgEntry>[];
  }
}

List<EpgEntry> _parseXmltvArgs(Map<String, String> args) =>
    parseXmltv(args['xml'] ?? '', args['id'] ?? '');

List<EpgEntry> parseXmltv(String xml, String channelId) {
  final out = <EpgEntry>[];
  DateTime? parseXmlTime(String v) {
    final m = RegExp(r'^(\d{14})\s*([+-]\d{4})?').firstMatch(v.trim());
    if (m == null) return null;
    final d = m.group(1)!;
    var dt = DateTime.utc(
      int.parse(d.substring(0, 4)), int.parse(d.substring(4, 6)),
      int.parse(d.substring(6, 8)), int.parse(d.substring(8, 10)),
      int.parse(d.substring(10, 12)), int.parse(d.substring(12, 14)),
    );
    final tz = m.group(2);
    if (tz != null) {
      final sign = tz.startsWith('-') ? -1 : 1;
      final off = Duration(
          hours: int.parse(tz.substring(1, 3)),
          minutes: int.parse(tz.substring(3, 5)));
      dt = dt.subtract(off * sign);
    }
    return dt.toLocal();
  }

  String unescape(String v) => v
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .trim();
  final progRe = RegExp(
      r'<programme\s+[^>]*channel="([^"]*)"[^>]*>(.*?)</programme>',
      dotAll: true);
  for (final m in progRe.allMatches(xml)) {
    if (m.group(1) != channelId) continue;
    final tag = m.group(0)!;
    final start = RegExp(r'start="([^"]*)"').firstMatch(tag)?.group(1) ?? '';
    final stop = RegExp(r'stop="([^"]*)"').firstMatch(tag)?.group(1) ?? '';
    final inner = m.group(2) ?? '';
    final title =
        RegExp(r'<title[^>]*>(.*?)</title>', dotAll: true)
                .firstMatch(inner)
                ?.group(1) ??
            '';
    final desc = RegExp(r'<desc[^>]*>(.*?)</desc>', dotAll: true)
            .firstMatch(inner)
            ?.group(1) ??
        '';
    if (title.trim().isEmpty) continue;
    out.add(EpgEntry(unescape(title), parseXmlTime(start),
        parseXmlTime(stop), unescape(desc)));
  }
  out.sort((a, b) =>
      (a.start ?? DateTime(2100)).compareTo(b.start ?? DateTime(2100)));
  final now = DateTime.now();
  return out.where((e) => e.end == null || e.end!.isAfter(now)).toList();
}

String _maybeBase64(String s) {
  final t = s.trim();
  if (t.isEmpty) return t;
  // عناوين EPG في Xtream غالبًا Base64.
  if (t.length % 4 == 0 &&
      RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(t) &&
      !t.contains(' ')) {
    try {
      final decoded = utf8.decode(base64.decode(t));
      if (decoded.trim().isNotEmpty &&
          !decoded.contains('\uFFFD')) {
        return decoded.trim();
      }
    } catch (_) {}
  }
  return t;
}

List<EpgEntry> parseEpgList(Object? raw) {
  final out = <EpgEntry>[];
  if (raw is! List) return out;
  for (final e in raw) {
    if (e is! Map) continue;
    DateTime? parseTs(Object? v) {
      final n = int.tryParse((v ?? '').toString());
      if (n != null && n > 0) {
        return DateTime.fromMillisecondsSinceEpoch(n * 1000);
      }
      return DateTime.tryParse((v ?? '').toString());
    }

    out.add(EpgEntry(
      _maybeBase64((e['title'] ?? '').toString()),
      parseTs(e['start_timestamp'] ?? e['start']),
      parseTs(e['stop_timestamp'] ?? e['end']),
      _maybeBase64((e['description'] ?? '').toString()),
    ));
  }
  out.sort((a, b) => (a.start ?? DateTime(2100))
      .compareTo(b.start ?? DateTime(2100)));
  return out;
}

/// تحويل قائمة Xtream الخام لعناصر (بيشتغل في isolate للقوائم الكبيرة).
List<Map<String, dynamic>> _parseXtreamItems(Map<String, String> args) {
  final type = args['type'] ?? 'live';
  Object? decoded;
  try {
    decoded = jsonDecode(args['body'] ?? '');
  } catch (_) {
    return <Map<String, dynamic>>[];
  }
  if (decoded is! List) return <Map<String, dynamic>>[];
  final out = <Map<String, dynamic>>[];
  for (final e in decoded) {
    if (e is! Map) continue;
    final id = (e['stream_id'] ?? e['series_id'] ?? '').toString();
    final name = (e['name'] ?? '').toString().trim();
    if (id.isEmpty || name.isEmpty) continue;
    out.add(<String, dynamic>{
      'id': id,
      'name': name,
      'image': (e['stream_icon'] ?? e['cover'] ?? '').toString(),
      'categoryId': (e['category_id'] ?? '').toString(),
      'type': type,
      'ext': (e['container_extension'] ?? '').toString(),
      'rating': (e['rating'] ?? '').toString(),
      'plot': (e['plot'] ?? '').toString(),
      'duration': '',
      'directUrl': '',
    });
  }
  return out;
}

List<Map<String, dynamic>> _parseXtreamCategories(String body) {
  Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    return <Map<String, dynamic>>[];
  }
  if (decoded is! List) return <Map<String, dynamic>>[];
  final out = <Map<String, dynamic>>[];
  for (final e in decoded) {
    if (e is! Map) continue;
    final id = (e['category_id'] ?? '').toString();
    final name = (e['category_name'] ?? '').toString().trim();
    if (id.isEmpty || name.isEmpty) continue;
    out.add(<String, dynamic>{'id': id, 'name': name});
  }
  return out;
}

class XtreamClient {
  final XtreamCreds creds;
  const XtreamClient(this.creds);

  Uri _apiUri(String? action, [Map<String, String>? extra]) {
    final params = <String, String>{
      'username': creds.user,
      'password': creds.pass,
      if (action != null) 'action': action,
      ...?extra,
    };
    return Uri.parse('${creds.server}/player_api.php')
        .replace(queryParameters: params);
  }

  Future<String> _getBody(Uri uri,
      {void Function(int bytes, int? total)? onProgress}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'SmakovicTV/1.1');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response =
          await request.close().timeout(const Duration(seconds: 45));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      // مهلة خمول بس: الرد مهما كبر يكمل طول ما البيانات بتوصل،
      // والتقدم بيتبعت أول بأول عشان مؤشر التحميل يبقى حقيقي.
      final total =
          response.contentLength > 0 ? response.contentLength : null;
      final buf = StringBuffer();
      var bytes = 0;
      await for (final chunk in response
          .timeout(const Duration(seconds: 120))
          .transform(const Utf8Decoder(allowMalformed: true))) {
        buf.write(chunk);
        bytes += chunk.length;
        onProgress?.call(bytes, total);
      }
      return buf.toString();
    } finally {
      client.close(force: true);
    }
  }

  /// التأكد من الاشتراك: بيرجع تاريخ الانتهاء لو موجود.
  Future<String?> authenticate() async {
    final body = await _getBody(_apiUri(null));
    final decoded = jsonDecode(body);
    if (decoded is Map && decoded['user_info'] is Map) {
      final info = decoded['user_info'] as Map;
      final auth = (info['auth'] ?? '').toString();
      if (auth != '1') {
        throw const FormatException('auth failed');
      }
      final exp = int.tryParse((info['exp_date'] ?? '').toString());
      if (exp != null && exp > 0) {
        final dt = DateTime.fromMillisecondsSinceEpoch(exp * 1000);
        return '${dt.year}/${dt.month.toString().padLeft(2, '0')}/${dt.day.toString().padLeft(2, '0')}';
      }
      return null;
    }
    throw const FormatException('bad auth response');
  }

  Future<List<XtreamCategory>> categories(String type,
      {void Function(int bytes, int? total)? onProgress}) async {
    final action = type == 'live'
        ? 'get_live_categories'
        : type == 'movie'
            ? 'get_vod_categories'
            : 'get_series_categories';
    final body = await _getBody(_apiUri(action), onProgress: onProgress);
    final maps = await compute(_parseXtreamCategories, body);
    return maps
        .map((m) => XtreamCategory(
            (m['id'] ?? '').toString(), (m['name'] ?? '').toString()))
        .toList();
  }

  Future<List<XtreamItem>> items(String type,
      {void Function(int bytes, int? total)? onProgress}) async {
    final action = type == 'live'
        ? 'get_live_streams'
        : type == 'movie'
            ? 'get_vod_streams'
            : 'get_series';
    final body = await _getBody(_apiUri(action), onProgress: onProgress);
    final maps =
        await compute(_parseXtreamItems, {'body': body, 'type': type});
    return maps.map(XtreamItem.fromJson).toList();
  }

  Future<Map<String, dynamic>> seriesInfo(String seriesId) async {
    final body = await _getBody(
        _apiUri('get_series_info', {'series_id': seriesId}));
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return decoded.cast<String, dynamic>();
    return <String, dynamic>{};
  }

  Future<List<EpgEntry>> shortEpg(String streamId) async {
    final body = await _getBody(_apiUri(
        'get_short_epg', {'stream_id': streamId}));
    final decoded = jsonDecode(body);
    if (decoded is Map) return parseEpgList(decoded['epg_listings']);
    return <EpgEntry>[];
  }

  String streamUrl(XtreamItem item) {
    if (item.directUrl.isNotEmpty) return item.directUrl;
    final u = Uri.encodeComponent(creds.user);
    final p = Uri.encodeComponent(creds.pass);
    switch (item.type) {
      case 'movie':
        final ext = item.ext.isEmpty ? 'mp4' : item.ext;
        return '${creds.server}/movie/$u/$p/${item.id}.$ext';
      case 'series':
        final ext = item.ext.isEmpty ? 'mp4' : item.ext;
        return '${creds.server}/series/$u/$p/${item.id}.$ext';
      default:
        // HLS عشان الجودة تتظبط تلقائيًا على أعلى مستوى متاح.
        return '${creds.server}/live/$u/$p/${item.id}.m3u8';
    }
  }

  String episodeUrl(String episodeId, String ext) {
    final u = Uri.encodeComponent(creds.user);
    final p = Uri.encodeComponent(creds.pass);
    final e = ext.isEmpty ? 'mp4' : ext;
    return '${creds.server}/series/$u/$p/$episodeId.$e';
  }
}

// ---------- كاش قوائم Xtream: فتح فوري + تحديث في الخلفية ----------
// قوائم الأفلام والمسلسلات ضخمة، فبتتحفظ مضغوطة على الجهاز وبتتفتح
// فورًا من الكاش، والتحديث من السيرفر بيحصل في الخلفية من غير ما
// الشاشة تقف على دوران فاضي. اسم الملف بصمة من السيرفر والمستخدم
// بس، من غير كلمة سر.
String _catalogCacheKey(XtreamCreds creds, String type) {
  final raw = '${creds.server}|${creds.user}|$type';
  var h = 0x811c9dc5;
  for (final c in raw.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return '${h.toRadixString(16)}_$type';
}

typedef CatalogData = (List<XtreamCategory>, List<XtreamItem>, int);
final Map<String, CatalogData> _catalogMemCache = <String, CatalogData>{};
final Map<String, Future<CatalogData>> _catalogInflight =
    <String, Future<CatalogData>>{};

Map<String, dynamic> _decodeCatalogCache(String text) {
  try {
    final d = jsonDecode(text);
    if (d is Map<String, dynamic>) return d;
  } catch (_) {}
  return <String, dynamic>{};
}

Future<File> _catalogCacheFile(String key) async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory('${docs.path}/smakovic_tv_catalog');
  if (!await dir.exists()) await dir.create(recursive: true);
  return File('${dir.path}/catalog_$key.json.gz');
}

/// الكاش المحفوظ (ذاكرة ثم قرص) أو null لو مفيش.
Future<CatalogData?> loadXtreamCatalogCached(
    XtreamClient client, String type) async {
  final key = _catalogCacheKey(client.creds, type);
  final mem = _catalogMemCache[key];
  if (mem != null) return mem;
  try {
    final file = await _catalogCacheFile(key);
    if (!await file.exists()) return null;
    final text = await file
        .openRead()
        .transform(gzip.decoder)
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final d = await compute(_decodeCatalogCache, text);
    final cats = <XtreamCategory>[
      for (final e in (d['cats'] as List? ?? const []))
        if (e is Map)
          XtreamCategory((e['id'] ?? '').toString(),
              (e['name'] ?? '').toString()),
    ];
    final items = <XtreamItem>[
      for (final e in (d['items'] as List? ?? const []))
        if (e is Map<String, dynamic>)
          XtreamItem.fromJson(e)
        else if (e is Map)
          XtreamItem.fromJson(e.cast<String, dynamic>()),
    ];
    if (items.isEmpty) return null;
    final data = (cats, items, (d['atMs'] as num?)?.toInt() ?? 0);
    _catalogMemCache[key] = data;
    return data;
  } catch (_) {
    return null;
  }
}

Future<void> _saveXtreamCatalogCache(
    String key, List<XtreamCategory> cats, List<XtreamItem> items) async {
  try {
    final file = await _catalogCacheFile(key);
    final text = jsonEncode(<String, dynamic>{
      'atMs': DateTime.now().millisecondsSinceEpoch,
      'cats': [
        for (final c in cats) {'id': c.id, 'name': c.name}
      ],
      'items': [for (final e in items) e.toJson()],
    });
    final sink = file.openWrite();
    final gz = gzip.encoder.startChunkedConversion(sink);
    gz.add(utf8.encode(text));
    gz.close();
    await sink.done;
  } catch (_) {}
}

/// جلب القائمة من السيرفر (طلب واحد مشترك لو اتطلبت مرتين)،
/// وحفظها في الكاش. التقدم بالبايت أثناء التنزيل.
Future<CatalogData> fetchXtreamCatalog(XtreamClient client, String type,
    {void Function(int bytes, int? total)? onProgress}) {
  final key = _catalogCacheKey(client.creds, type);
  return _catalogInflight.putIfAbsent(key, () async {
    try {
      final results = await Future.wait<dynamic>([
        client.categories(type),
        client.items(type, onProgress: onProgress),
      ]);
      final cats = results[0] as List<XtreamCategory>;
      final items = results[1] as List<XtreamItem>;
      final data =
          (cats, items, DateTime.now().millisecondsSinceEpoch);
      _catalogMemCache[key] = data;
      unawaited(_saveXtreamCatalogCache(key, cats, items));
      return data;
    } finally {
      _catalogInflight.remove(key);
    }
  });
}

final Set<String> _catalogPrefetchDone = <String>{};

/// تحميل مسبق صامت للأفلام والمسلسلات في الخلفية بعد فتح IPTV،
/// واحدة ورا التانية، لو الكاش مش موجود أو عدى عليه ٦ ساعات.
Future<void> prefetchXtreamCatalogs(XtreamClient client) async {
  for (final type in const ['live', 'movie', 'series']) {
    final key = _catalogCacheKey(client.creds, type);
    if (!_catalogPrefetchDone.add(key)) continue;
    try {
      final cached = await loadXtreamCatalogCached(client, type);
      final ageMs =
          DateTime.now().millisecondsSinceEpoch - (cached?.$3 ?? 0);
      if (cached != null && ageMs < 6 * 60 * 60 * 1000) continue;
      await fetchXtreamCatalog(client, type);
    } catch (_) {}
  }
}

bool _isKidsText(String s) {
  final t = s.toLowerCase();
  return t.contains('kids') ||
      t.contains('children') ||
      t.contains('kid ') ||
      t.contains('أطفال') ||
      t.contains('اطفال') ||
      t.contains('كرتون') ||
      t.contains('cartoon');
}

String _fmtClock(DateTime? dt) {
  if (dt == null) return '--:--';
  return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

/// صفحة IPTV الكاملة: رئيسية / قنوات / أفلام / مسلسلات / ميديا / مفضلة.
/// كل قسم شاشة مستقلة بتصنيفاتها وبحثها.
class IptvPage extends StatefulWidget {
  const IptvPage({super.key});
  @override
  State<IptvPage> createState() => _IptvPageState();
}

class _IptvPageState extends State<IptvPage> {
  XtreamCreds? _creds;
  String? _expiry;
  bool _loadingCreds = true;
  int _tab = 0;
  // تبويبات اتفتحت بس هي اللي بتتبني وتتحمّل (كسول): قبل كده الست
  // شاشات كانت بتتحمّل مرة واحدة وده كان بيعلّق فتح IPTV.
  final Set<int> _visitedTabs = <int>{0};
  void _goTab(int i) => setState(() { _tab = i; _visitedTabs.add(i); });
  String _profile = 'الأساسي';
  List<String> _profiles = <String>['الأساسي'];
  bool _kidsOn = false;
  String? _kidsPin;
  String _liveCategoryHint = '';
  bool _hasM3u = false;
  bool _showLogin = false;
  List<XtreamAccount> _accounts = <XtreamAccount>[];
  XtreamAccount? _activeAccount;
  XtreamAccount? _editingAccount;
  String _m3uActiveId = '';
  int _revision = 0;

  final TextEditingController _nameCtl = TextEditingController();
  final TextEditingController _serverCtl = TextEditingController();
  final TextEditingController _userCtl = TextEditingController();
  final TextEditingController _passCtl = TextEditingController();
  bool _loggingIn = false;
  String? _loginError;
  bool _showPass = false;

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _serverCtl.dispose();
    _userCtl.dispose();
    _passCtl.dispose();
    super.dispose();
  }

  Future<void> _loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    final accounts = await loadXtreamAccounts();
    final activeId = await activeXtreamAccountId();
    final m3uLists = await loadM3uLists();
    final m3uActiveId = await activeM3uListId();
    if (!mounted) return;
    XtreamAccount? active;
    for (final a in accounts) {
      if (a.id == activeId) active = a;
    }
    active ??= accounts.isEmpty ? null : accounts.first;
    setState(() {
      _accounts = accounts;
      _activeAccount = active;
      _creds = active?.creds;
      _expiry = active?.expiry;
      _profiles = prefs.getStringList(_kXtProfilesKey) ?? <String>['الأساسي'];
      if (_profiles.isEmpty) _profiles = <String>['الأساسي'];
      _profile = prefs.getString(_kXtProfileKey) ?? _profiles.first;
      if (!_profiles.contains(_profile)) _profile = _profiles.first;
      _kidsOn = prefs.getBool(_kKidsOnKey) ?? false;
      _kidsPin = prefs.getString(_kKidsPinKey);
      _hasM3u = m3uLists.isNotEmpty;
      _m3uActiveId = m3uActiveId ?? '';
      _loadingCreds = false;
    });
    // الأفلام والمسلسلات يتحمّلوا في الخلفية من بدري، ففتحهم بعد
    // كده يبقى فوري من الكاش.
    final creds = _creds;
    if (creds != null) {
      unawaited(Future<void>.delayed(const Duration(seconds: 3),
          () => prefetchXtreamCatalogs(XtreamClient(creds))));
    }
  }

  void _openLogin({XtreamAccount? editing}) {
    _editingAccount = editing;
    _nameCtl.text = editing?.name ?? '';
    _serverCtl.text = editing?.server ?? '';
    _userCtl.text = editing?.user ?? '';
    _passCtl.text = editing?.pass ?? '';
    setState(() {
      _loginError = null;
      _showLogin = true;
    });
  }

  Future<void> _login() async {
    final server = XtreamCreds.normalizeServer(_serverCtl.text);
    final user = _userCtl.text.trim();
    final pass = _passCtl.text.trim();
    if (server.isEmpty || user.isEmpty || pass.isEmpty) {
      setState(() => _loginError = 'املأ السيرفر واسم المستخدم وكلمة السر');
      return;
    }
    setState(() {
      _loggingIn = true;
      _loginError = null;
    });
    try {
      final creds = XtreamCreds(server, user, pass);
      final expiry = await XtreamClient(creds).authenticate();
      final editing = _editingAccount;
      final account = XtreamAccount(
        id: editing?.id ?? _newEntryId(),
        name: _nameCtl.text.trim().isNotEmpty
            ? _nameCtl.text.trim()
            : (editing?.name ?? 'حسابي ${_accounts.length + 1}'),
        server: server, user: user, pass: pass, expiry: expiry,
      );
      final accounts = <XtreamAccount>[
        for (final a in _accounts)
          if (a.id != account.id) a,
        account,
      ];
      // الحساب الجديد/المعدل بيبقى هو الشغال على طول.
      await saveXtreamAccounts(accounts, account.id);
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _activeAccount = account;
        _creds = creds;
        _expiry = expiry;
        _editingAccount = null;
        _showLogin = false;
        _tab = 0;
        _revision++;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loginError =
          'الدخول ما نجحش. اتأكد من رابط السيرفر واسم المستخدم وكلمة السر بتوع اشتراكك، وإن الاشتراك لسه ساري.');
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _activateAccount(XtreamAccount account) async {
    await saveXtreamAccounts(_accounts, account.id);
    if (!mounted) return;
    setState(() {
      _activeAccount = account;
      _creds = account.creds;
      _expiry = account.expiry;
      _tab = 0;
      _revision++;
    });
  }

  Future<void> _deleteAccount(XtreamAccount account) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('حذف حساب ${account.name}؟'),
        content: const Text(
            'هيتمسح السيرفر واسم المستخدم وكلمة السر بتوع الحساب ده من الجهاز بس. باقي الحسابات مش هتتأثر.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('لأ')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('امسح الحساب')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final accounts =
        _accounts.where((a) => a.id != account.id).toList();
    final activeId = _activeAccount?.id == account.id
        ? (accounts.isEmpty ? null : accounts.first.id)
        : _activeAccount?.id;
    await saveXtreamAccounts(accounts, activeId);
    if (!mounted) return;
    XtreamAccount? active;
    for (final a in accounts) {
      if (a.id == activeId) active = a;
    }
    setState(() {
      _accounts = accounts;
      _activeAccount = active;
      _creds = active?.creds;
      _expiry = active?.expiry;
      _tab = 0;
      _revision++;
    });
  }

  /// ورقة حسابات Xtream: تبديل وتعديل وحذف وإضافة حساب جديد.
  Future<void> _showAccounts() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => sheetSafe(ctx, Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('حسابات IPTV بتاعتي 📡',
                  style:
                      TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              const Text(
                  'كل حساب باسم يختاره، والتبديل بينهم من هنا. البيانات على جهازك بس.',
                  style: TextStyle(color: Colors.white60)),
              const SizedBox(height: 12),
              if (_accounts.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('لسه مفيش حسابات Xtream محفوظة.'),
                ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _accounts.length,
                  itemBuilder: (context, i) {
                    final a = _accounts[i];
                    final active = a.id == _activeAccount?.id;
                    return Card(
                      color: active
                          ? const Color(0xFF14532D)
                          : kLuxSurface,
                      child: ListTile(
                        leading: Icon(
                            active
                                ? Icons.check_circle
                                : Icons.satellite_alt,
                            color: const Color(0xFF22C55E)),
                        title: Text(a.name,
                            style:
                                const TextStyle(fontWeight: FontWeight.w900)),
                        subtitle: Text(
                          '${active ? 'شغال دلوقتي ✅ • ' : ''}${a.server}'
                          '${a.expiry == null ? '' : ' • لحد ${a.expiry}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: PopupMenuButton<String>(
                          tooltip: 'خيارات الحساب',
                          onSelected: (v) async {
                            if (v == 'activate') {
                              await _activateAccount(a);
                              setSheet(() {});
                            } else if (v == 'edit') {
                              Navigator.pop(ctx);
                              _openLogin(editing: a);
                            } else if (v == 'delete') {
                              await _deleteAccount(a);
                              setSheet(() {});
                            }
                          },
                          itemBuilder: (_) => <PopupMenuEntry<String>>[
                            if (!active)
                              const PopupMenuItem<String>(
                                  value: 'activate',
                                  child: Text('▶️ شغّل الحساب ده')),
                            const PopupMenuItem<String>(
                                value: 'edit',
                                child: Text('✏️ تعديل الحساب')),
                            const PopupMenuItem<String>(
                                value: 'delete',
                                child: Text('🗑️ حذف الحساب')),
                          ],
                        ),
                        onTap: active
                            ? null
                            : () async {
                                await _activateAccount(a);
                                setSheet(() {});
                              },
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  _openLogin();
                },
                icon: const Icon(Icons.add),
                label: const Text('حساب Xtream جديد'),
              ),
            ],
          ),
        )),
      ),
    );
  }

  Future<void> _openM3uLists() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const M3uListsPage()),
    );
    if (!mounted) return;
    final lists = await loadM3uLists();
    final activeId = await activeM3uListId();
    if (!mounted) return;
    setState(() {
      _hasM3u = lists.isNotEmpty;
      _m3uActiveId = activeId ?? '';
      if (changed == true) _revision++;
    });
  }

  Future<void> _switchProfile(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kXtProfileKey, name);
    if (mounted) setState(() => _profile = name);
  }

  Future<void> _addProfile() async {
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('بروفايل جديد 👤'),
        content: TextField(
          controller: ctl,
          decoration: const InputDecoration(hintText: 'اسم البروفايل'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('ضيف'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || _profiles.contains(name)) return;
    final prefs = await SharedPreferences.getInstance();
    final updated = <String>[..._profiles, name];
    await prefs.setStringList(_kXtProfilesKey, updated);
    if (!mounted) return;
    setState(() => _profiles = updated);
    await _switchProfile(name);
  }

  Future<bool> _askPin(String title) async {
    final ctl = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          keyboardType: TextInputType.number,
          obscureText: true,
          maxLength: 4,
          decoration: const InputDecoration(hintText: '٤ أرقام'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('تمام'),
          ),
        ],
      ),
    );
    return entered != null && entered == _kidsPin;
  }

  Future<void> _toggleKids() async {
    final prefs = await SharedPreferences.getInstance();
    if (!_kidsOn) {
      if (_kidsPin == null || _kidsPin!.isEmpty) {
        final ctl = TextEditingController();
        final pin = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('وضع الأطفال 🧒'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                    'هيظهر محتوى الأطفال بس. حط رقم سري ٤ أرقام عشان تقدر تقفله بعدين.'),
                const SizedBox(height: 10),
                TextField(
                  controller: ctl,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  maxLength: 4,
                  decoration:
                      const InputDecoration(hintText: 'الرقم السري'),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إلغاء')),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
                child: const Text('شغّل وضع الأطفال'),
              ),
            ],
          ),
        );
        if (pin == null || pin.length != 4) return;
        await prefs.setString(_kKidsPinKey, pin);
        _kidsPin = pin;
      }
      await prefs.setBool(_kKidsOnKey, true);
      if (mounted) setState(() => _kidsOn = true);
    } else {
      final ok = await _askPin('اقفل وضع الأطفال 🔒');
      if (!ok) return;
      await prefs.setBool(_kKidsOnKey, false);
      if (mounted) setState(() => _kidsOn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingCreds) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final creds = _creds;
    // محتوى M3U يشتغل في نفس الشاشات حتى من غير حساب Xtream.
    if (_showLogin || (creds == null && !_hasM3u)) return _loginScreen();
    final client =
        XtreamClient(creds ?? const XtreamCreds('', '', ''));
    final pages = <Widget>[
      _IptvHome(
        key: ValueKey(
            'home-$_profile-${_activeAccount?.id}-$_m3uActiveId-$_revision'),
        client: client,
        profile: _profile,
        kidsOn: _kidsOn,
        expiry: _expiry,
        onOpenTab: (tab, [String hint = '']) {
          _liveCategoryHint = hint;
          _goTab(tab);
        },
      ),
      _CatalogSection(
        key: ValueKey('live-$_profile-$_kidsOn-$_liveCategoryHint-${_activeAccount?.id}-$_m3uActiveId-$_revision'),
        client: client,
        type: 'live',
        title: 'القنوات 📺',
        profile: _profile,
        kidsOn: _kidsOn,
        initialCategory: _liveCategoryHint,
      ),
      _CatalogSection(
        key: ValueKey('movie-$_profile-$_kidsOn-${_activeAccount?.id}-$_m3uActiveId-$_revision'),
        client: client,
        type: 'movie',
        title: 'الأفلام 🎬',
        profile: _profile,
        kidsOn: _kidsOn,
      ),
      _CatalogSection(
        key: ValueKey('series-$_profile-$_kidsOn-${_activeAccount?.id}-$_m3uActiveId-$_revision'),
        client: client,
        type: 'series',
        title: 'المسلسلات 📺',
        profile: _profile,
        kidsOn: _kidsOn,
      ),
      const _MediaSection(),
      _FavoritesSection(
        key: ValueKey('fav-$_profile-${_activeAccount?.id}-$_revision'),
        client: client,
        profile: _profile,
      ),
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kLuxBg,
        title: Text(_kidsOn
            ? 'Smakovic TV 🧒 أطفال'
            : 'IPTV 📡 ${_activeAccount?.name ?? 'قوائم M3U'}'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'البروفايل',
            icon: const Icon(Icons.account_circle),
            onSelected: (v) {
              if (v == '__add') {
                _addProfile();
              } else {
                _switchProfile(v);
              }
            },
            itemBuilder: (_) => <PopupMenuEntry<String>>[
              for (final p in _profiles)
                PopupMenuItem<String>(
                  value: p,
                  child: Text('${p == _profile ? '✅ ' : ''}$p'),
                ),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                  value: '__add', child: Text('➕ بروفايل جديد')),
            ],
          ),
          IconButton(
            tooltip: 'وضع الأطفال',
            icon: Icon(_kidsOn ? Icons.lock : Icons.child_care),
            onPressed: _toggleKids,
          ),
          IconButton(
            tooltip: 'قوائم M3U / M3U8 بتاعتي',
            icon: const Icon(Icons.folder_open),
            onPressed: _openM3uLists,
          ),
          IconButton(
            tooltip: 'حسابات IPTV',
            icon: const Icon(Icons.switch_account),
            onPressed: _showAccounts,
          ),
          IconButton(
            tooltip: 'مباريات اليوم ⚽',
            icon: const Icon(Icons.sports_soccer),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const MatchesTodayPage()),
            ),
          ),
          IconButton(
            tooltip: 'الإعدادات ⚙️',
            icon: const Icon(Icons.settings),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SettingsPage()),
              );
              if (mounted) {
                await _loadSaved();
                if (mounted) setState(() => _revision++);
              }
            },
          ),
        ],
      ),
      body: _WatermarkBackground(child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 720;
          final content = Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1920),
              child: IndexedStack(
                index: _tab,
                children: [
                  for (var i = 0; i < pages.length; i++)
                    if (_visitedTabs.contains(i))
                      pages[i]
                    else
                      const SizedBox.shrink(),
                ],
              ),
            ),
          );
          if (!wide) return content;
          // تابلت وويندوز: سكة تنقل جانبية بدل الشريط السفلي.
          return Row(
            children: [
              NavigationRail(
                extended: constraints.maxWidth >= 1100,
                selectedIndex: _tab,
                onDestinationSelected: _goTab,
                labelType: constraints.maxWidth >= 1100
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                destinations: const [
                  NavigationRailDestination(
                      icon: Icon(Icons.home), label: Text('الرئيسية')),
                  NavigationRailDestination(
                      icon: Icon(Icons.live_tv), label: Text('قنوات')),
                  NavigationRailDestination(
                      icon: Icon(Icons.movie), label: Text('أفلام')),
                  NavigationRailDestination(
                      icon: Icon(Icons.video_library),
                      label: Text('مسلسلات')),
                  NavigationRailDestination(
                      icon: Icon(Icons.folder_open), label: Text('ميديا')),
                  NavigationRailDestination(
                      icon: Icon(Icons.star), label: Text('مفضلة')),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: content),
            ],
          );
        },
      )),
      bottomNavigationBar: MediaQuery.of(context).size.width >= 720
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: _goTab,
              destinations: const [
                NavigationDestination(
                    icon: Icon(Icons.home), label: 'الرئيسية'),
                NavigationDestination(
                    icon: Icon(Icons.live_tv), label: 'قنوات'),
                NavigationDestination(
                    icon: Icon(Icons.movie), label: 'أفلام'),
                NavigationDestination(
                    icon: Icon(Icons.video_library), label: 'مسلسلات'),
                NavigationDestination(
                    icon: Icon(Icons.folder_open), label: 'ميديا'),
                NavigationDestination(
                    icon: Icon(Icons.star), label: 'مفضلة'),
              ],
            ),
    );
  }

  Widget _loginScreen() {
    InputDecoration deco(String hint, IconData icon) => InputDecoration(
          hintText: hint,
          prefixIcon: Icon(icon),
          filled: true,
          fillColor: kLuxSurface,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
        );
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kLuxBg,
        title: Text(_editingAccount == null
            ? 'حساب IPTV جديد 📡'
            : 'تعديل ${_editingAccount!.name} 📡'),
        leading: (_accounts.isNotEmpty || _hasM3u)
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() {
                  _showLogin = false;
                  _editingAccount = null;
                }),
              )
            : null,
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            18, 18, 18, 18 + MediaQuery.of(context).viewPadding.bottom),
        children: [
          const Icon(Icons.satellite_alt,
              size: 64, color: Color(0xFF22C55E)),
          const SizedBox(height: 12),
          const Text(
            'دخّل بيانات اشتراك IPTV بتاعك انت (Xtream Codes)\nوهتلاقي قنوات وأفلام ومسلسلات اشتراكك كلها هنا.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70, height: 1.6),
          ),
          const SizedBox(height: 8),
          const Text(
            'البيانات بتتحفظ على جهازك بس، والبرنامج مفيهوش أي سيرفر جاهز.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
          if (_loginError != null) ...[
            const SizedBox(height: 14),
            Card(
              color: const Color(0xFF7F1D1D),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_loginError!),
              ),
            ),
          ],
          const SizedBox(height: 20),
          TextField(
            controller: _nameCtl,
            decoration: deco('اسم الحساب (زي: اشتراك البيت)', Icons.label_outline),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _serverCtl,
            keyboardType: TextInputType.url,
            textDirection: TextDirection.ltr,
            decoration: deco('رابط السيرفر  http://example-server:8080',
                Icons.dns),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _userCtl,
            textDirection: TextDirection.ltr,
            decoration: deco('اسم المستخدم', Icons.person),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passCtl,
            obscureText: !_showPass,
            textDirection: TextDirection.ltr,
            decoration: deco('كلمة السر', Icons.lock).copyWith(
              suffixIcon: IconButton(
                icon: Icon(
                    _showPass ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showPass = !_showPass),
              ),
            ),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _loggingIn ? null : _login,
            icon: _loggingIn
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  )
                : const Icon(Icons.login),
            label: Text(_editingAccount == null
                ? 'دخول وحفظ الحساب ✅'
                : 'حفظ التعديل ✅'),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: _openM3uLists,
            icon: const Icon(Icons.folder_open),
            label: const Text('قوائم M3U / M3U8 بتاعتي 📂'),
          ),
          if (_accounts.isNotEmpty) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _showAccounts,
              icon: const Icon(Icons.switch_account),
              label: Text('حساباتي المحفوظة (${_accounts.length})'),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------- تخزين المفضلة وآخر ما اتشاف (لكل بروفايل) ----------
String _favPrefsKey(String profile) => 'xt_favs_$profile';
String _recentPrefsKey(String profile) => 'xt_recent_$profile';

final Map<String, List<XtreamItem>> _storedItemsCache =
    <String, List<XtreamItem>>{};

Future<List<XtreamItem>> _loadStoredItems(String key) async {
  final cached = _storedItemsCache[key];
  if (cached != null) return List<XtreamItem>.from(cached);
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(key) ?? <String>[];
    final loaded = raw
        .map((s) {
          try {
            final d = jsonDecode(s);
            if (d is Map<String, dynamic>) return XtreamItem.fromJson(d);
            if (d is Map) {
              return XtreamItem.fromJson(d.cast<String, dynamic>());
            }
          } catch (_) {}
          return null;
        })
        .whereType<XtreamItem>()
        .toList();
    _storedItemsCache[key] = List<XtreamItem>.from(loaded);
    return loaded;
  } catch (_) {
    return <XtreamItem>[];
  }
}

Future<void> _saveStoredItems(String key, List<XtreamItem> items) async {
  _storedItemsCache[key] = List<XtreamItem>.from(items);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setStringList(
      key, items.map((e) => jsonEncode(e.toJson())).toList());
}

Future<void> _pushRecent(String profile, XtreamItem item) async {
  final list = await _loadStoredItems(_recentPrefsKey(profile));
  list.removeWhere((e) => e.favKey == item.favKey);
  list.insert(0, item);
  await _saveStoredItems(
      _recentPrefsKey(profile), list);
}

Future<bool> _toggleStoredFav(String profile, XtreamItem item) async {
  final list = await _loadStoredItems(_favPrefsKey(profile));
  final exists = list.any((e) => e.favKey == item.favKey);
  if (exists) {
    list.removeWhere((e) => e.favKey == item.favKey);
  } else {
    list.insert(0, item);
  }
  await _saveStoredItems(_favPrefsKey(profile), list);
  return !exists;
}

Playable _xtreamPlayable(
  XtreamClient client,
  XtreamItem item, {
  String subtitle = '',
}) {
  return Playable(
    name: item.name,
    url: client.streamUrl(item),
    subtitle: subtitle.isNotEmpty
        ? subtitle
        : (item.type == 'live'
            ? 'بث مباشر 📡'
            : item.type == 'movie'
                ? 'فيلم 🎬'
                : 'مسلسل 📺'),
    isLive: item.type == 'live',
    resumeKey: item.type == 'live' ? null : 'xt_${item.type}_${item.id}',
    poster: item.image.isEmpty ? null : item.image,
    headers: item.headers,
    group: item.groupName,
  );
}

void _playXtream(
  BuildContext context,
  XtreamClient client,
  XtreamItem item,
  String profile, {
  String subtitle = '',
  List<XtreamItem>? queue,
}) {
  _pushRecent(profile, item);
  // قائمة التنقل للقنوات المباشرة بس، بنفس ترتيب الشاشة اللي فتح منها.
  final liveQueue = (queue ?? const <XtreamItem>[])
      .where((e) => e.type == 'live')
      .toList();
  final idx = liveQueue.indexWhere((e) => e.id == item.id && e.directUrl == item.directUrl);
  final playlist = (item.type == 'live' && liveQueue.length > 1 && idx >= 0)
      ? liveQueue.map((e) => _xtreamPlayable(client, e)).toList()
      : const <Playable>[];
  final base = _xtreamPlayable(client, item, subtitle: subtitle);
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => PlayerPage(
        playable: Playable(
          name: base.name,
          url: base.url,
          subtitle: base.subtitle,
          isLive: base.isLive,
          resumeKey: base.resumeKey,
          poster: base.poster,
          playlist: playlist,
          index: idx < 0 ? 0 : idx,
          headers: base.headers,
          group: base.group,
        ),
      ),
    ),
  );
}

Widget _posterImage(String url, IconData fallback) {
  if (url.isEmpty) {
    return Container(
      color: const Color(0xFF211B12),
      child: Icon(fallback, size: 44, color: Colors.white38),
    );
  }
  return Image.network(
    url,
    fit: BoxFit.cover,
    gaplessPlayback: true,
    cacheWidth: legacyCacheWidth(240),
    filterQuality: FilterQuality.low,
    errorBuilder: (_, __, ___) => Container(
      color: const Color(0xFF211B12),
      child: Icon(fallback, size: 44, color: Colors.white38),
    ),
    loadingBuilder: (context, child, progress) =>
        progress == null ? child : Container(color: const Color(0xFF211B12)),
  );
}

// ---------- الشاشة الرئيسية الغنية ----------
class _IptvHome extends StatefulWidget {
  final XtreamClient client;
  final String profile;
  final bool kidsOn;
  final String? expiry;
  final void Function(int tab, [String hint]) onOpenTab;
  const _IptvHome({
    super.key,
    required this.client,
    required this.profile,
    required this.kidsOn,
    required this.expiry,
    required this.onOpenTab,
  });
  @override
  State<_IptvHome> createState() => _IptvHomeState();
}

class _IptvHomeState extends State<_IptvHome> {
  List<XtreamItem> _recent = <XtreamItem>[];
  List<XtreamItem> _favs = <XtreamItem>[];
  List<XtreamCategory> _liveCats = <XtreamCategory>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_IptvHome old) {
    super.didUpdateWidget(old);
    if (old.profile != widget.profile || old.kidsOn != widget.kidsOn) {
      _load();
    }
  }

  Future<void> _load() async {
    final recent = await _loadStoredItems(_recentPrefsKey(widget.profile));
    final favs = await _loadStoredItems(_favPrefsKey(widget.profile));
    if (mounted) {
      setState(() {
        _recent = recent;
        _favs = favs;
      });
    }
    try {
      final cats = await widget.client.categories('live');
      if (mounted) setState(() => _liveCats = cats);
    } catch (_) {}
  }

  Widget _row(String title, List<XtreamItem> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
          child: Text(title,
              style:
                  const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
        ),
        SizedBox(
          height: _Screen.of(context).isPhone ? 176 : 208,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final item = items[i];
              return SizedBox(
                width: _Screen.of(context).isPhone ? 118 : 146,
                child: _FocusRing(
                  radius: 14,
                  child: Card(
                  color: kLuxSurface,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  child: InkWell(
                    onTap: () => _openItem(context, item, items),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _posterImage(
                            item.image,
                            item.type == 'live'
                                ? Icons.live_tv
                                : Icons.movie,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _openItem(BuildContext context, XtreamItem item,
      [List<XtreamItem>? queue]) {
    if (item.type == 'series' && item.directUrl.isEmpty) {
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _SeriesDetailPage(
            client: widget.client, item: item, profile: widget.profile),
      ));
    } else if (item.type == 'movie') {
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _MovieDetailPage(
            client: widget.client, item: item, profile: widget.profile),
      ));
    } else {
      _playXtream(context, widget.client, item, widget.profile,
          queue: queue);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = widget.kidsOn
        ? _liveCats.where((c) => _isKidsText(c.name)).toList()
        : _liveCats;
    final screen = _Screen.of(context);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        cacheExtent: legacyDeviceActive ? 240 : 480,
        children: [
          _LuxuryHeader(
            subtitle: widget.kidsOn
                ? 'وضع الأطفال 🧒'
                : 'قنواتك وأفلامك ومسلسلاتك في مكان واحد',
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(screen.pad, 14, screen.pad, 4),
            child: Text(
              widget.kidsOn ? 'أهلًا بيك 🧒' : 'أهلًا يا مدير 👋',
              style:
                  const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'بروفايل: ${widget.profile}'
              '${widget.expiry == null ? '' : ' • الاشتراك لحد ${widget.expiry}'}',
              style: const TextStyle(color: Colors.white60),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => widget.onOpenTab(1),
                    icon: const Icon(Icons.live_tv),
                    label: const Text('قنوات'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => widget.onOpenTab(2),
                    icon: const Icon(Icons.movie),
                    label: const Text('أفلام'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => widget.onOpenTab(3),
                    icon: const Icon(Icons.video_library),
                    label: const Text('مسلسلات'),
                  ),
                ),
              ],
            ),
          ),
          _row('آخر ما اتشاف ▶️', _recent),
          _row('المفضلة ⭐', _favs),
          if (cats.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 18, 16, 8),
              child: Text('أقسام القنوات 📂',
                  style:
                      TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
            ),
            SizedBox(
              height: 48,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: cats.length,
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ActionChip(
                    label: Text(cats[i].name),
                    onPressed: () => widget.onOpenTab(1, cats[i].id),
                  ),
                ),
              ),
            ),
          ],
          if (_recent.isEmpty && _favs.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'ابدأ من تبويب القنوات أو الأفلام أو المسلسلات تحت، وآخر ما تشوفه ومفضلتك هيظهروا هنا.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60, height: 1.6),
              ),
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

// ---------- شاشة كتالوج مستقلة (قنوات / أفلام / مسلسلات) ----------
class _CatalogSection extends StatefulWidget {
  final XtreamClient client;
  final String type;
  final String title;
  final String profile;
  final bool kidsOn;
  final String initialCategory;
  const _CatalogSection({
    super.key,
    required this.client,
    required this.type,
    required this.title,
    required this.profile,
    required this.kidsOn,
    this.initialCategory = '',
  });
  @override
  State<_CatalogSection> createState() => _CatalogSectionState();
}

class _CatalogSectionState extends State<_CatalogSection> {
  bool _loading = true;
  bool _refreshing = false;
  String _progressText = '';
  double? _progressValue;
  int _lastProgressMs = 0;
  String? _error;
  List<XtreamCategory> _cats = <XtreamCategory>[];
  List<XtreamItem> _items = <XtreamItem>[];
  String _catId = '';
  String _query = '';
  Set<String> _favKeys = <String>{};
  final TextEditingController _search = TextEditingController();
  Timer? _debounce;
  // فهرس بحث جاهز + نتيجة محفوظة: البحث على قوائم ضخمة من غير تجميد.
  List<String> _searchIndex = <String>[];
  List<XtreamItem>? _visibleCache;
  String _visibleKey = '';
  bool _sortBySignal = false;
  bool _foldersMode = true; // فولدرات الأقسام تحت بعضها
  final Set<String> _openFolders = <String>{};
  bool _foldersTouched = false;
  Timer? _signalRefresh;
  // كاش تجميع الفولدرات: التجميع بيتحسب مرة واحدة لنفس القائمة.
  Map<String, List<XtreamItem>>? _folderGroupsCache;
  List<XtreamItem>? _folderGroupsFor;

  @override
  void initState() {
    super.initState();
    SignalChecker.revision.addListener(_onSignalChanged);
    _catId = widget.initialCategory;
    _load();
  }

  void _onSignalChanged() {
    if (!_sortBySignal) return;
    _signalRefresh?.cancel();
    _signalRefresh = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    SignalChecker.revision.removeListener(_onSignalChanged);
    _signalRefresh?.cancel();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// تطبيق قائمة (من الكاش أو السيرفر) مع محتوى M3U في نفس الشاشة.
  Future<void> _applyCatalog(List<XtreamCategory> xtCats,
      List<XtreamItem> xtItems, List<XtreamItem> favs) async {
    var cats = xtCats;
    var items = xtItems;
    final (m3uCats, m3uItems) = await loadM3uCatalog(widget.type);
    cats = <XtreamCategory>[...cats, ...m3uCats];
    items = <XtreamItem>[...items, ...m3uItems];
    final catNames = <String, String>{
      for (final c in cats)
        c.id: c.name.replaceFirst(RegExp(r'^📂\s*'), ''),
    };
    for (var i = 0; i < items.length; i++) {
      if (items[i].groupName.isEmpty) {
        items[i] =
            items[i].withGroup(catNames[items[i].categoryId] ?? 'قنوات');
      }
      if (i % 8000 == 7999) {
        await Future<void>.delayed(Duration.zero);
        if (!mounted) return;
      }
    }
    if (!mounted) return;
    if (widget.kidsOn) {
      final kidCatIds =
          cats.where((c) => _isKidsText(c.name)).map((c) => c.id).toSet();
      cats = cats.where((c) => kidCatIds.contains(c.id)).toList();
      items = items
          .where((e) =>
              kidCatIds.contains(e.categoryId) || _isKidsText(e.name))
          .toList();
    }
    _searchIndex = List<String>.filled(items.length, '');
    _visibleCache = null;
    unawaited(_buildSearchIndex(items));
    setState(() {
      _cats = cats;
      _items = items;
      _favKeys = favs.map((e) => e.favKey).toSet();
      _loading = false;
      if (_catId.isNotEmpty && !cats.any((c) => c.id == _catId)) {
        _catId = '';
      }
    });
  }

  void _onDownloadProgress(int bytes, int? total) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastProgressMs < 250) return;
    _lastProgressMs = now;
    if (!mounted) return;
    final mb = (bytes / 1048576).toStringAsFixed(1);
    setState(() {
      _progressValue =
          (total != null && total > 0) ? (bytes / total).clamp(0, 1) : null;
      _progressText = total != null && total > 0
          ? 'بيجيب القائمة من اشتراكك… $mb من ${(total / 1048576).toStringAsFixed(1)} ميجا'
          : 'بيجيب القائمة من اشتراكك… وصل $mb ميجا';
    });
  }

  Future<void> _load() async {
    final favs = await _loadStoredItems(_favPrefsKey(widget.profile));
    // الكاش أولًا: الشاشة تفتح فورًا، والتحديث يكمل في الخلفية.
    if (_items.isEmpty) {
      final cached =
          await loadXtreamCatalogCached(widget.client, widget.type);
      if (cached != null && mounted) {
        await _applyCatalog(cached.$1, cached.$2, favs);
      }
    }
    if (!mounted) return;
    setState(() {
      _refreshing = true;
      _error = null;
      _progressText = 'بيجيب القائمة من اشتراكك…';
      _progressValue = null;
      if (_items.isEmpty) _loading = true;
    });
    try {
      final fresh = await fetchXtreamCatalog(widget.client, widget.type,
          onProgress: _onDownloadProgress);
      if (!mounted) return;
      if (fresh.$2.isEmpty && _items.isEmpty) {
        // مفيش Xtream، يمكن M3U بس هو اللي شغال.
        await _applyCatalog(fresh.$1, fresh.$2, favs);
      } else if (fresh.$2.isNotEmpty) {
        await _applyCatalog(fresh.$1, fresh.$2, favs);
      }
      if (mounted) {
        setState(() {
          _refreshing = false;
          _loading = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      // لو الكاش معروض، الخطأ ما يخفيش القائمة.
      if (_items.isNotEmpty) {
        setState(() => _refreshing = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'التحديث من السيرفر ما وصلش، شغالين بآخر قائمة محفوظة')));
        return;
      }
      // آخر محاولة: محتوى M3U لوحده.
      try {
        await _applyCatalog(
            <XtreamCategory>[], <XtreamItem>[], favs);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _refreshing = false;
        _loading = false;
        if (_items.isEmpty) {
          _error =
              'القائمة ما وصلتش من السيرفر. اتأكد من النت وبيانات الاشتراك وحاول تاني.';
        }
      });
    }
  }

  Future<void> _buildSearchIndex(List<XtreamItem> items) async {
    for (var i = 0; i < items.length; i++) {
      if (!mounted || !identical(items, _items)) return;
      _searchIndex[i] = items[i].name.toLowerCase();
      if (i % 8000 == 7999) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    _visibleCache = null;
  }

  List<XtreamItem> get _visible {
    final q = _query.trim().toLowerCase();
    final key =
        '$_catId|$q|${identityHashCode(_items)}|${_items.length}|$_sortBySignal|${_sortBySignal ? SignalChecker.revision.value : 0}';
    final cached = _visibleCache;
    if (cached != null && _visibleKey == key) return cached;
    final out = <XtreamItem>[];
    for (var i = 0; i < _items.length; i++) {
      final e = _items[i];
      if (_catId.isNotEmpty && e.categoryId != _catId) continue;
      if (q.isNotEmpty &&
          !(i < _searchIndex.length && _searchIndex[i].isNotEmpty
              ? _searchIndex[i].contains(q)
              : e.name.toLowerCase().contains(q))) {
        continue;
      }
      out.add(e);
    }
    if (_sortBySignal && widget.type == 'live') {
      // الأسرع إشارة الأول، والمش شغالة آخر حاجة.
      out.sort((a, b) {
        final ia = SignalChecker.instance.info(widget.client.streamUrl(a));
        final ib = SignalChecker.instance.info(widget.client.streamUrl(b));
        final r = signalRank(ia?.status ?? kSignalUnknown)
            .compareTo(signalRank(ib?.status ?? kSignalUnknown));
        if (r != 0) return r;
        return (ia?.ms ?? 1 << 30).compareTo(ib?.ms ?? 1 << 30);
      });
    }
    _visibleKey = key;
    _visibleCache = out;
    return out;
  }

  void _openItem(XtreamItem item) {
    if (item.type == 'series' && item.directUrl.isEmpty) {
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _SeriesDetailPage(
            client: widget.client, item: item, profile: widget.profile),
      ));
    } else if (item.type == 'movie') {
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _MovieDetailPage(
            client: widget.client, item: item, profile: widget.profile),
      ));
    } else {
      // اللوحة الجانبية في المشغل محتاجة كل القنوات بمجموعاتها.
      _playXtream(context, widget.client, item, widget.profile,
          queue: _items);
    }
  }

  Future<void> _showEpg(XtreamItem item) async {
    final outerContext = context;
    final epgFuture =
        item.epgId.isNotEmpty ? m3uEpg(item.epgId) : widget.client.shortEpg(item.id);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => sheetSafe(ctx, Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
        child: FutureBuilder<List<EpgEntry>>(
          future: epgFuture,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final entries = snap.data ?? <EpgEntry>[];
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('📺 ${item.name}',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w900)),
                const SizedBox(height: 10),
                if (entries.isEmpty)
                  const Text('السيرفر مش مدي دليل برامج للقناة دي.',
                      style: TextStyle(color: Colors.white60)),
                if (entries.isNotEmpty)
                  SizedBox(
                    height: 320,
                    child: ListView.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, i) {
                        final e = entries[i];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                      '${_fmtClock(e.start)} - ${_fmtClock(e.end)}',
                                      style: const TextStyle(
                                          color: Colors.white54)),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      '${e.isNow ? '🔴 دلوقتي: ' : ''}${e.title}',
                                      style: TextStyle(
                                        fontWeight: e.isNow
                                            ? FontWeight.w900
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (e.isNow)
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  child: LinearProgressIndicator(
                                      value: e.progress),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _playXtream(outerContext, widget.client, item,
                        widget.profile,
                        queue: _visible);
                  },
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('شغّل القناة'),
                ),
              ],
            );
          },
        ),
      )),
    );
  }

  Widget _catalogCard(XtreamItem item, bool isLive) {
    final fav = _favKeys.contains(item.favKey);
    return _FocusRing(
      radius: 14,
      child: Card(
        color: kLuxSurface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: InkWell(
          onTap: () => _openItem(item),
          onLongPress: isLive ? () => _showEpg(item) : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _posterImage(item.image,
                        isLive ? Icons.live_tv : Icons.movie),
                    Positioned(
                      top: 2,
                      left: 2,
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(fav ? Icons.star : Icons.star_border,
                            color: fav
                                ? const Color(0xFFF59E0B)
                                : Colors.white70),
                        onPressed: () async {
                          final nowFav =
                              await _toggleStoredFav(widget.profile, item);
                          if (!mounted) return;
                          setState(() {
                            if (nowFav) {
                              _favKeys.add(item.favKey);
                            } else {
                              _favKeys.remove(item.favKey);
                            }
                          });
                        },
                      ),
                    ),
                    if (isLive)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: SignalBars(
                          url: widget.client.streamUrl(item),
                          headers: item.headers,
                          compact: true,
                        ),
                      ),
                    if (isLive)
                      Positioned(
                        bottom: 2,
                        left: 2,
                        child: IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'دليل البرامج',
                          icon: const Icon(Icons.info_outline,
                              color: Colors.white70),
                          onPressed: () => _showEpg(item),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700)),
                    if (item.rating.isNotEmpty && item.rating != '0')
                      Text('⭐ ${item.rating}',
                          style: const TextStyle(
                              fontSize: 11, color: Colors.white54)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// فولدرات الأقسام تحت بعضها: كل قسم فولدر باسمه وعدد قنواته،
  /// يفتح ويقفل، وقنواته تحته بمؤشر الإشارة. Slivers افتراضية
  /// فالقوائم الضخمة ما تعلّقش، والفحص للظاهر بس.
  Widget _foldersView(List<XtreamItem> visible, _Screen screen) {
    // التجميع بيتحسب مرة واحدة لنفس القائمة، مش مع كل إعادة رسم.
    final Map<String, List<XtreamItem>> groups;
    final cachedGroups = _folderGroupsCache;
    if (cachedGroups != null && identical(_folderGroupsFor, visible)) {
      groups = cachedGroups;
    } else {
      groups = <String, List<XtreamItem>>{};
      for (final item in visible) {
        final name = item.groupName.isEmpty ? 'قنوات' : item.groupName;
        groups.putIfAbsent(name, () => <XtreamItem>[]).add(item);
      }
      _folderGroupsCache = groups;
      _folderGroupsFor = visible;
    }
    final names = groups.keys.toList();
    final forceOpen = _query.trim().isNotEmpty || _catId.isNotEmpty;
    return CustomScrollView(
      cacheExtent: legacyDeviceActive ? 240 : 560,
      slivers: [
        for (var gi = 0; gi < names.length; gi++) ...[
          SliverToBoxAdapter(
            child: Builder(builder: (context) {
              final name = names[gi];
              final items = groups[name]!;
              final open = forceOpen ||
                  _openFolders.contains(name) ||
                  (!_foldersTouched && gi == 0);
              final fast = items
                  .where((e) =>
                      SignalChecker.instance
                          .info(widget.client.streamUrl(e))
                          ?.status ==
                      kSignalFast)
                  .length;
              return Padding(
                padding: EdgeInsets.fromLTRB(
                    screen.pad, gi == 0 ? 12 : 6, screen.pad, 6),
                child: Card(
                  color: kLuxSurface,
                  margin: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                        color: open ? kGold : kLuxBorder,
                        width: open ? 1.4 : 1),
                  ),
                  child: ListTile(
                    leading: Icon(open ? Icons.folder_open : Icons.folder,
                        color: kGoldLight, size: 30),
                    title: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w900, fontSize: 16)),
                    subtitle: Text(
                        '${items.length} قناة${fast > 0 ? ' • 🟢 $fast سريعة' : ''} • ${open ? 'مفتوح' : 'دوس يفتح'}',
                        style: const TextStyle(color: Colors.white60)),
                    trailing: Icon(
                        open ? Icons.expand_less : Icons.expand_more,
                        color: kGoldLight),
                    onTap: () => setState(() {
                      if (!_foldersTouched) {
                        _foldersTouched = true;
                        if (names.isNotEmpty) _openFolders.add(names.first);
                      }
                      if (_openFolders.contains(name)) {
                        _openFolders.remove(name);
                      } else {
                        _openFolders.add(name);
                      }
                    }),
                  ),
                ),
              );
            }),
          ),
          if (forceOpen ||
              _openFolders.contains(names[gi]) ||
              (!_foldersTouched && gi == 0))
            SliverPadding(
              padding: EdgeInsets.fromLTRB(screen.pad, 2, screen.pad, 10),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: screen.cardMaxWidth * 0.92,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.92,
                ),
                itemCount: groups[names[gi]]!.length,
                itemBuilder: (context, i) =>
                    _catalogCard(groups[names[gi]]![i], true),
              ),
            ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final screen = _Screen.of(context);
    final isLive = widget.type == 'live';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: (v) {
                    _debounce?.cancel();
                    _debounce = Timer(const Duration(milliseconds: 180),
                        () {
                      if (mounted) setState(() => _query = v);
                    });
                  },
                  decoration: InputDecoration(
                    hintText: 'دوّر في ${widget.title}…',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: kLuxSurface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              if (isLive)
                FilterChip(
                  label: const Text('📁 فولدرات'),
                  selected: _foldersMode,
                  onSelected: (v) => setState(() => _foldersMode = v),
                ),
              if (isLive)
                FilterChip(
                  label: const Text('📶 الأسرع'),
                  selected: _sortBySignal,
                  onSelected: (v) => setState(() => _sortBySignal = v),
                ),
              IconButton(
                tooltip: 'تحديث من السيرفر',
                icon: const Icon(Icons.refresh),
                onPressed: _refreshing ? null : _load,
              ),
              if (isLive)
                IconButton(
                  tooltip: 'دليل البرامج EPG',
                  icon: const Icon(Icons.calendar_month),
                  onPressed: visible.isEmpty
                      ? null
                      : () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => _EpgPage(
                                client: widget.client,
                                channels: visible,
                                profile: widget.profile,
                              ),
                            ),
                          ),
                ),
            ],
          ),
        ),
        if (_cats.isNotEmpty)
          SizedBox(
            height: 50,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _cats.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 4, vertical: 8),
                    child: ChoiceChip(
                      label: const Text('الكل'),
                      selected: _catId.isEmpty,
                      onSelected: (_) => setState(() => _catId = ''),
                    ),
                  );
                }
                final cat = _cats[i - 1];
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  child: ChoiceChip(
                    label: Text(cat.name),
                    selected: _catId == cat.id,
                    onSelected: (_) => setState(() => _catId = cat.id),
                  ),
                );
              },
            ),
          ),
        if (_refreshing && !_loading)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: _progressValue),
                const SizedBox(height: 4),
                Text(
                    _progressText.isEmpty
                        ? 'بيحدّث القائمة في الخلفية…'
                        : 'بيحدّث في الخلفية… $_progressText',
                    style: const TextStyle(
                        color: Colors.white54, fontSize: 12)),
              ],
            ),
          ),
        Expanded(
          child: _loading
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 40),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LinearProgressIndicator(value: _progressValue),
                        const SizedBox(height: 14),
                        Text(
                            _progressText.isEmpty
                                ? 'بيجيب القائمة من اشتراكك…'
                                : _progressText,
                            textAlign: TextAlign.center),
                        const SizedBox(height: 6),
                        const Text(
                            'أول مرة بس، بعد كده هتفتح فورًا من الكاش',
                            style: TextStyle(color: Colors.white54)),
                      ],
                    ),
                  ),
                )
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!,
                                textAlign: TextAlign.center,
                                style:
                                    const TextStyle(color: Colors.white70)),
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              onPressed: _load,
                              icon: const Icon(Icons.refresh),
                              label: const Text('حاول تاني'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : visible.isEmpty
                      ? const Center(
                          child: Text('مفيش حاجة هنا',
                              style: TextStyle(color: Colors.white60)),
                        )
                      : (isLive && _foldersMode)
                          ? _foldersView(visible, screen)
                          : GridView.builder(
                              padding: EdgeInsets.all(screen.pad),
                              cacheExtent: legacyDeviceActive ? 240 : 560,
                              gridDelegate:
                                  SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: isLive
                                    ? screen.cardMaxWidth * 0.92
                                    : screen.cardMaxWidth * 0.82,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: 12,
                                childAspectRatio: isLive ? 0.92 : 0.62,
                              ),
                              itemCount: visible.length,
                              itemBuilder: (context, i) =>
                                  _catalogCard(visible[i], isLive),
                            ),
        ),
      ],
    );
  }
}

// ---------- دليل البرامج EPG شبكي ----------
class _EpgPage extends StatefulWidget {
  final XtreamClient client;
  final List<XtreamItem> channels;
  final String profile;
  const _EpgPage({
    required this.client,
    required this.channels,
    required this.profile,
  });
  @override
  State<_EpgPage> createState() => _EpgPageState();
}

class _EpgPageState extends State<_EpgPage> {
  final Map<String, Future<List<EpgEntry>>> _futures =
      <String, Future<List<EpgEntry>>>{};
  Future<List<EpgEntry>> _epgFor(XtreamItem ch) =>
      _futures.putIfAbsent(
          ch.id,
          () => ch.epgId.isNotEmpty
              ? m3uEpg(ch.epgId)
              : widget.client.shortEpg(ch.id));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kLuxBg,
        title: const Text('دليل البرامج EPG 🗓️'),
      ),
      body: ListView.builder(
        itemCount: widget.channels.length,
        itemBuilder: (context, i) {
          final ch = widget.channels[i];
          return Card(
            color: kLuxSurface,
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: ListTile(
              leading: SizedBox(
                width: 52,
                height: 52,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: _posterImage(ch.image, Icons.live_tv),
                ),
              ),
              title: Text(ch.name,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: FutureBuilder<List<EpgEntry>>(
                future: _epgFor(ch),
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Text('بيجيب الدليل…',
                        style: TextStyle(color: Colors.white54));
                  }
                  final entries = snap.data ?? <EpgEntry>[];
                  if (entries.isEmpty) {
                    return const Text('مفيش دليل للقناة دي',
                        style: TextStyle(color: Colors.white54));
                  }
                  final now = entries.firstWhere((e) => e.isNow,
                      orElse: () => entries.first);
                  final idx = entries.indexOf(now);
                  final next =
                      idx + 1 < entries.length ? entries[idx + 1] : null;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '🔴 ${_fmtClock(now.start)} ${now.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      if (now.isNow)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child:
                              LinearProgressIndicator(value: now.progress),
                        ),
                      if (next != null)
                        Text('⏭️ ${_fmtClock(next.start)} ${next.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white54)),
                    ],
                  );
                },
              ),
              trailing: const Icon(Icons.play_circle_fill,
                  color: Color(0xFF22C55E)),
              onTap: () => _playXtream(context, widget.client, ch, widget.profile,
                      queue: widget.channels),
            ),
          );
        },
      ),
    );
  }
}

// ---------- تفاصيل فيلم ----------
class _MovieDetailPage extends StatelessWidget {
  final XtreamClient client;
  final XtreamItem item;
  final String profile;
  const _MovieDetailPage({
    required this.client,
    required this.item,
    required this.profile,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kLuxBg,
        title: const Text('فيلم 🎬'),
      ),
      body: ListView(
        children: [
          SizedBox(
            height: 340,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _posterImage(item.image, Icons.movie),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, kLuxBg],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name,
                    style: const TextStyle(
                        fontSize: 24, fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    if (item.rating.isNotEmpty && item.rating != '0')
                      Chip(label: Text('⭐ ${item.rating}')),
                    if (item.ext.isNotEmpty)
                      Chip(label: Text(item.ext.toUpperCase())),
                  ],
                ),
                if (item.plot.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(item.plot,
                      style: const TextStyle(
                          color: Colors.white70, height: 1.7)),
                ],
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () =>
                            _playXtream(context, client, item, profile),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('شغّل الفيلم ▶️'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filledTonal(
                      tooltip: 'المفضلة',
                      icon: const Icon(Icons.star_border),
                      onPressed: () async {
                        final nowFav =
                            await _toggleStoredFav(profile, item);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content: Text(nowFav
                                    ? 'اتضاف للمفضلة ⭐'
                                    : 'اتشال من المفضلة')),
                          );
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'لو وقفت في النص، البرنامج هيكمّل من مكان ما وقفت المرة الجاية.',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- تفاصيل مسلسل وحلقاته ----------
class _SeriesDetailPage extends StatefulWidget {
  final XtreamClient client;
  final XtreamItem item;
  final String profile;
  const _SeriesDetailPage({
    required this.client,
    required this.item,
    required this.profile,
  });
  @override
  State<_SeriesDetailPage> createState() => _SeriesDetailPageState();
}

class _SeriesDetailPageState extends State<_SeriesDetailPage> {
  bool _loading = true;
  String? _error;
  Map<String, List<Map<String, dynamic>>> _seasons =
      <String, List<Map<String, dynamic>>>{};
  String _season = '';
  String _plot = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await widget.client.seriesInfo(widget.item.id);
      final episodes = info['episodes'];
      final seasons = <String, List<Map<String, dynamic>>>{};
      if (episodes is Map) {
        for (final entry in episodes.entries) {
          final list = entry.value;
          if (list is List) {
            seasons[entry.key.toString()] = list
                .whereType<Map>()
                .map((e) => e.cast<String, dynamic>())
                .toList()
              ..sort((a, b) => (int.tryParse(
                          (a['episode_num'] ?? '0').toString()) ??
                      0)
                  .compareTo(
                      int.tryParse((b['episode_num'] ?? '0').toString()) ??
                          0));
          }
        }
      }
      final infoMap = info['info'];
      if (!mounted) return;
      setState(() {
        _seasons = seasons;
        _season = seasons.keys.isEmpty ? '' : seasons.keys.first;
        _plot = infoMap is Map
            ? (infoMap['plot'] ?? widget.item.plot).toString()
            : widget.item.plot;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'حلقات المسلسل ما وصلتش من السيرفر. حاول تاني.';
      });
    }
  }

  void _playEpisode(Map<String, dynamic> ep) {
    final epId = (ep['id'] ?? '').toString();
    final ext = (ep['container_extension'] ?? 'mp4').toString();
    final title = (ep['title'] ?? '').toString().trim();
    final num = (ep['episode_num'] ?? '').toString();
    final name =
        '${widget.item.name} • موسم $_season حلقة $num${title.isEmpty ? '' : ' • $title'}';
    final item = XtreamItem(
      id: epId,
      name: name,
      image: widget.item.image,
      type: 'episode',
      ext: ext,
      directUrl: widget.client.episodeUrl(epId, ext),
    );
    _pushRecent(widget.profile, item);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          playable: Playable(
            name: name,
            url: item.directUrl,
            subtitle: 'مسلسل 📺',
            isLive: false,
            resumeKey: 'xt_episode_$epId',
            poster: widget.item.image.isEmpty ? null : widget.item.image,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final episodes = _seasons[_season] ?? <Map<String, dynamic>>[];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kLuxBg,
        title: const Text('مسلسل 📺'),
        actions: [
          IconButton(
            tooltip: 'المفضلة',
            icon: const Icon(Icons.star_border),
            onPressed: () async {
              final nowFav =
                  await _toggleStoredFav(widget.profile, widget.item);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                      content: Text(
                          nowFav ? 'اتضاف للمفضلة ⭐' : 'اتشال من المفضلة')),
                );
              }
            },
          ),
        ],
      ),
      body: ListView(
        children: [
          SizedBox(
            height: 300,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _posterImage(widget.item.image, Icons.video_library),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, kLuxBg],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.item.name,
                    style: const TextStyle(
                        fontSize: 24, fontWeight: FontWeight.w900)),
                if (widget.item.rating.isNotEmpty &&
                    widget.item.rating != '0') ...[
                  const SizedBox(height: 6),
                  Chip(label: Text('⭐ ${widget.item.rating}')),
                ],
                if (_plot.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(_plot,
                      style: const TextStyle(
                          color: Colors.white70, height: 1.7)),
                ],
              ],
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(30),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text(_error!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('حاول تاني'),
                  ),
                ],
              ),
            )
          else if (_seasons.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('السيرفر مش مدي حلقات للمسلسل ده.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white60)),
            )
          else ...[
            SizedBox(
              height: 50,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final s in _seasons.keys)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 8),
                      child: ChoiceChip(
                        label: Text('موسم $s'),
                        selected: _season == s,
                        onSelected: (_) => setState(() => _season = s),
                      ),
                    ),
                ],
              ),
            ),
            for (final ep in episodes)
              ListTile(
                leading: const Icon(Icons.play_circle_fill,
                    color: Color(0xFF22C55E), size: 34),
                title: Text(
                  'حلقة ${ep['episode_num'] ?? ''}'
                  '${(ep['title'] ?? '').toString().trim().isEmpty ? '' : ' • ${ep['title']}'}',
                ),
                subtitle: Text(
                  ((ep['info'] is Map)
                          ? ((ep['info'] as Map)['duration'] ?? '')
                              .toString()
                          : '')
                      .toString(),
                  style: const TextStyle(color: Colors.white54),
                ),
                onTap: () => _playEpisode(ep),
              ),
            const SizedBox(height: 20),
          ],
        ],
      ),
    );
  }
}

// ---------- قسم الميديا: ملفات الجهاز والروابط المباشرة ----------
class _MediaSection extends StatefulWidget {
  const _MediaSection();
  @override
  State<_MediaSection> createState() => _MediaSectionState();
}

class _MediaSectionState extends State<_MediaSection> {
  final TextEditingController _linkCtl = TextEditingController();
  List<String> _recent = <String>[];

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
    _linkCtl.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(
        () => _recent = prefs.getStringList(_kMediaRecentKey) ?? <String>[]);
  }

  Future<void> _remember(String value) async {
    final prefs = await SharedPreferences.getInstance();
    final list = <String>[value, ..._recent.where((e) => e != value)];
    await prefs.setStringList(_kMediaRecentKey, list);
    if (mounted) setState(() => _recent = list);
  }

  void _play(String url, String name) {
    _remember(url);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          playable: Playable(
            name: name,
            url: url,
            subtitle: 'ميديا 🎞️',
            isLive: url.contains('.m3u8'),
            resumeKey: url.contains('.m3u8')
                ? null
                : 'media_${url.hashCode}',
          ),
        ),
      ),
    );
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const [
          'mp4', 'mkv', 'avi', 'mov', 'webm', 'ts', 'm3u8',
          'mp3', 'aac', 'm4a', 'wav', 'ogg', 'flac',
        ],
      );
      final path = result?.files.single.path;
      if (path == null || path.isEmpty) return;
      final name = path.split(RegExp(r'[\\/]')).last;
      _play(path, name);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('ما قدرناش نفتح اختيار الملفات على الجهاز ده')),
      );
    }
  }

  void _playLink() {
    final url = _linkCtl.text.trim();
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('حط رابط ميديا مباشر صح')),
      );
      return;
    }
    _play(url, uri.pathSegments.isEmpty ? 'رابط ميديا' : uri.pathSegments.last);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('مركز الميديا 🎞️',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
        const SizedBox(height: 6),
        const Text(
          'شغّل فيديو أو صوت من جهازك أو من رابط مباشر: MP4 / MKV / AVI / MOV / TS / MP3 / AAC وغيرها قدر ما جهازك يدعم.',
          style: TextStyle(color: Colors.white60, height: 1.6),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: _pickFile,
          icon: const Icon(Icons.folder_open),
          label: const Text('اختار ملف من الجهاز 📂'),
        ),
        const SizedBox(height: 22),
        const Text('أو رابط ميديا مباشر',
            style: TextStyle(fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        TextField(
          controller: _linkCtl,
          keyboardType: TextInputType.url,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            hintText: 'https://…/video.mp4',
            filled: true,
            fillColor: kLuxSurface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          onPressed: _playLink,
          icon: const Icon(Icons.play_arrow),
          label: const Text('شغّل الرابط ▶️'),
        ),
        if (_recent.isNotEmpty) ...[
          const SizedBox(height: 24),
          const Text('آخر ميديا اتشغلت',
              style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          for (final r in _recent)
            Card(
              color: kLuxSurface,
              child: ListTile(
                leading: const Icon(Icons.play_circle_fill,
                    color: Color(0xFF22C55E)),
                title: Text(r.split('/').last,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(r,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54)),
                onTap: () => _play(r, r.split('/').last),
              ),
            ),
        ],
      ],
    );
  }
}

// ---------- المفضلة ----------
class _FavoritesSection extends StatefulWidget {
  final XtreamClient client;
  final String profile;
  const _FavoritesSection({super.key, required this.client, required this.profile});
  @override
  State<_FavoritesSection> createState() => _FavoritesSectionState();
}

class _FavoritesSectionState extends State<_FavoritesSection> {
  List<XtreamItem> _favs = <XtreamItem>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_FavoritesSection old) {
    super.didUpdateWidget(old);
    if (old.profile != widget.profile) _load();
  }

  Future<void> _load() async {
    final favs = await _loadStoredItems(_favPrefsKey(widget.profile));
    if (!mounted) return;
    setState(() {
      _favs = favs;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_favs.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'لسه مفيش مفضلة ⭐\nدوس النجمة على أي قناة أو فيلم أو مسلسل وهيظهر هنا.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white60, height: 1.6),
          ),
        ),
      );
    }
    final width = MediaQuery.of(context).size.width;
    final columns = gridColumns(width > 1600
        ? 9
        : (width > 1300
            ? 8
            : (width > 1100 ? 6 : (width > 700 ? 5 : (width > 450 ? 4 : 3)))));
    return RefreshIndicator(
      onRefresh: _load,
      child: GridView.builder(
        padding: const EdgeInsets.all(14),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.68,
        ),
        itemCount: _favs.length,
        itemBuilder: (context, i) {
          final item = _favs[i];
          return Card(
            color: kLuxSurface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
            child: InkWell(
              onTap: () {
                if (item.type == 'series' && item.directUrl.isEmpty) {
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => _SeriesDetailPage(
                        client: widget.client,
                        item: item,
                        profile: widget.profile),
                  ));
                } else if (item.type == 'movie') {
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => _MovieDetailPage(
                        client: widget.client,
                        item: item,
                        profile: widget.profile),
                  ));
                } else {
                  _playXtream(context, widget.client, item, widget.profile,
                      queue: _favs);
                }
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _posterImage(item.image, Icons.star),
                        Positioned(
                          top: 2,
                          left: 2,
                          child: IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.star,
                                color: Color(0xFFF59E0B)),
                            onPressed: () async {
                              await _toggleStoredFav(widget.profile, item);
                              await _load();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// ============================================================
// الإعدادات ⚙️ — الحسابات الشغالة، الجهاز والمشغلات، والتحكم
// في كل حاجة في البرنامج. كل إعداد بيتحفظ وبيتطبق فعلًا.
// ============================================================
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  DateTime _lastSliderRevision = DateTime.fromMillisecondsSinceEpoch(0);
  List<XtreamAccount> _accounts = <XtreamAccount>[];
  String? _activeAccountId;
  List<M3uListEntry> _lists = <M3uListEntry>[];
  String? _activeListId;
  List<String> _profiles = <String>['الأساسي'];
  String _profile = 'الأساسي';
  bool _kidsOn = false;
  bool _hasPin = false;
  int _mediaRecent = 0;
  bool _loading = true;
  bool _updatingLists = false;
  String? _updateProgress;

  AppSettings get _set => AppSettings.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final accounts = await loadXtreamAccounts();
    final activeAccountId = await activeXtreamAccountId();
    final lists = await loadM3uLists();
    final activeListId = await activeM3uListId();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _activeAccountId = activeAccountId ??
          (accounts.isEmpty ? null : accounts.first.id);
      _lists = lists;
      _activeListId =
          activeListId ?? (lists.isEmpty ? null : lists.first.id);
      _profiles = prefs.getStringList(_kXtProfilesKey) ?? <String>['الأساسي'];
      if (_profiles.isEmpty) _profiles = <String>['الأساسي'];
      _profile = prefs.getString(_kXtProfileKey) ?? _profiles.first;
      if (!_profiles.contains(_profile)) _profile = _profiles.first;
      _kidsOn = prefs.getBool(_kKidsOnKey) ?? false;
      _hasPin = (prefs.getString(_kKidsPinKey) ?? '').isNotEmpty;
      _mediaRecent =
          (prefs.getStringList(_kMediaRecentKey) ?? <String>[]).length;
      _loading = false;
    });
  }

  void _snack(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<bool> _confirm(String title, String body, String okLabel) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('لأ')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(okLabel)),
        ],
      ),
    );
    return ok == true;
  }

  // ---------- حسابات Xtream ----------
  Future<void> _activateAccount(XtreamAccount a) async {
    await saveXtreamAccounts(_accounts, a.id);
    if (!mounted) return;
    setState(() => _activeAccountId = a.id);
    _snack('الحساب الشغال دلوقتي: ${a.name} ✅');
  }

  Future<void> _deleteAccount(XtreamAccount a) async {
    if (!await _confirm('حذف حساب ${a.name}؟',
        'هيتمسح السيرفر واسم المستخدم وكلمة السر بتوع الحساب ده من الجهاز بس. باقي الحسابات مش هتتأثر.',
        'امسح الحساب')) {
      return;
    }
    final accounts = _accounts.where((e) => e.id != a.id).toList();
    final activeId = _activeAccountId == a.id
        ? (accounts.isEmpty ? null : accounts.first.id)
        : _activeAccountId;
    await saveXtreamAccounts(accounts, activeId);
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _activeAccountId = activeId;
    });
  }

  Future<void> _addOrEditAccount([XtreamAccount? existing]) async {
    final nameCtl = TextEditingController(text: existing?.name ?? '');
    final serverCtl = TextEditingController(text: existing?.server ?? '');
    final userCtl = TextEditingController(text: existing?.user ?? '');
    final passCtl = TextEditingController(text: existing?.pass ?? '');
    var busy = false;
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null
              ? 'حساب Xtream جديد 📡'
              : 'تعديل ${existing.name} 📡'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error != null) ...[
                  Text(error!,
                      style: const TextStyle(color: Colors.redAccent)),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: nameCtl,
                  decoration: const InputDecoration(
                      hintText: 'اسم الحساب (زي: اشتراك البيت)'),
                ),
                TextField(
                  controller: serverCtl,
                  keyboardType: TextInputType.url,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                      hintText: 'رابط السيرفر http://example-server:8080'),
                ),
                TextField(
                  controller: userCtl,
                  textDirection: TextDirection.ltr,
                  decoration:
                      const InputDecoration(hintText: 'اسم المستخدم'),
                ),
                TextField(
                  controller: passCtl,
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  decoration:
                      const InputDecoration(hintText: 'كلمة السر'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: const Text('إلغاء')),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final server =
                          XtreamCreds.normalizeServer(serverCtl.text);
                      final user = userCtl.text.trim();
                      final pass = passCtl.text.trim();
                      if (server.isEmpty || user.isEmpty || pass.isEmpty) {
                        setDlg(() =>
                            error = 'املأ السيرفر واسم المستخدم وكلمة السر');
                        return;
                      }
                      setDlg(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        final expiry =
                            await XtreamClient(XtreamCreds(server, user, pass))
                                .authenticate();
                        final account = XtreamAccount(
                          id: existing?.id ?? _newEntryId(),
                          name: nameCtl.text.trim().isNotEmpty
                              ? nameCtl.text.trim()
                              : (existing?.name ??
                                  'حسابي ${_accounts.length + 1}'),
                          server: server,
                          user: user,
                          pass: pass,
                          expiry: expiry,
                        );
                        final accounts = <XtreamAccount>[
                          for (final e in _accounts)
                            if (e.id != account.id) e,
                          account,
                        ];
                        await saveXtreamAccounts(accounts, account.id);
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (_) {
                        setDlg(() {
                          busy = false;
                          error =
                              'الدخول ما نجحش. اتأكد من رابط السيرفر واسم المستخدم وكلمة السر بتوع اشتراكك، وإن الاشتراك لسه ساري.';
                        });
                      }
                    },
              child: Text(busy ? 'بيتحقق…' : 'دخول وحفظ ✅'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && mounted) {
      await _load();
      _snack('اتحفظ الحساب وبقى هو الشغال ✅');
    }
  }

  // ---------- قوائم M3U / M3U8 ----------
  Future<void> _activateList(M3uListEntry e) async {
    await saveM3uLists(_lists, e.id);
    if (!mounted) return;
    setState(() => _activeListId = e.id);
    _snack('القائمة الشغالة دلوقتي: ${e.name} ✅');
  }

  Future<void> _deleteList(M3uListEntry e) async {
    if (!await _confirm('حذف ${e.name}؟',
        'هيتمسح محتوى القائمة دي من الجهاز بس. باقي القوائم مش هتتأثر.',
        'امسح')) {
      return;
    }
    final lists = _lists.where((x) => x.id != e.id).toList();
    final activeId = _activeListId == e.id
        ? (lists.isEmpty ? null : lists.first.id)
        : _activeListId;
    await saveM3uLists(lists, activeId);
    if (!mounted) return;
    setState(() {
      _lists = lists;
      _activeListId = activeId;
    });
  }

  Future<void> _openM3uLists() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const M3uListsPage()),
    );
    if (mounted) await _load();
  }

  // ---------- البروفايلات ووضع الأطفال ----------
  Future<void> _switchProfile(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kXtProfileKey, name);
    if (mounted) setState(() => _profile = name);
  }

  Future<String?> _askText(String title, String hint,
      {bool pin = false, String initial = ''}) async {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: pin ? TextInputType.number : TextInputType.text,
          obscureText: pin,
          maxLength: pin ? 4 : null,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('تمام')),
        ],
      ),
    );
  }

  Future<void> _addProfile() async {
    final name = await _askText('بروفايل جديد 👤', 'اسم البروفايل');
    if (name == null || name.isEmpty || _profiles.contains(name)) return;
    final prefs = await SharedPreferences.getInstance();
    final updated = <String>[..._profiles, name];
    await prefs.setStringList(_kXtProfilesKey, updated);
    if (!mounted) return;
    setState(() => _profiles = updated);
    await _switchProfile(name);
  }

  Future<void> _deleteProfile(String name) async {
    if (_profiles.length <= 1) {
      _snack('لازم يفضل بروفايل واحد على الأقل');
      return;
    }
    if (!await _confirm('حذف بروفايل $name؟',
        'هيتمسح البروفايل ومفضلته وآخر ما اتشاف بتاعه من الجهاز.', 'امسح')) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final updated = _profiles.where((e) => e != name).toList();
    await prefs.setStringList(_kXtProfilesKey, updated);
    await prefs.remove(_favPrefsKey(name));
    await prefs.remove(_recentPrefsKey(name));
    if (!mounted) return;
    setState(() => _profiles = updated);
    if (_profile == name) await _switchProfile(updated.first);
  }

  Future<bool> _checkPin(String title) async {
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString(_kKidsPinKey) ?? '';
    if (pin.isEmpty) return true;
    final entered = await _askText(title, '٤ أرقام', pin: true);
    return entered == pin;
  }

  Future<void> _toggleKids(bool on) async {
    final prefs = await SharedPreferences.getInstance();
    if (on) {
      if (!_hasPin) {
        final pin = await _askText(
            'وضع الأطفال 🧒 — حط رقم سري ٤ أرقام', 'الرقم السري',
            pin: true);
        if (pin == null || pin.length != 4) return;
        await prefs.setString(_kKidsPinKey, pin);
        _hasPin = true;
      }
      await prefs.setBool(_kKidsOnKey, true);
      if (mounted) setState(() => _kidsOn = true);
    } else {
      if (!await _checkPin('اقفل وضع الأطفال 🔒')) {
        _snack('الرقم السري غلط');
        return;
      }
      await prefs.setBool(_kKidsOnKey, false);
      if (mounted) setState(() => _kidsOn = false);
    }
  }

  Future<void> _changePin() async {
    if (_hasPin && !await _checkPin('الرقم السري الحالي 🔒')) {
      _snack('الرقم السري غلط');
      return;
    }
    final pin =
        await _askText('الرقم السري الجديد 🧒', '٤ أرقام', pin: true);
    if (pin == null || pin.length != 4) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKidsPinKey, pin);
    if (mounted) setState(() => _hasPin = true);
    _snack('اتغير الرقم السري ✅');
  }

  // ---------- مسح وتحديث وإعادة ضبط ----------
  Future<void> _clearRecent() async {
    if (!await _confirm('مسح آخر ما اتشاف؟',
        'هيتمسح آخر ما اتشاف لكل البروفايلات وآخر روابط الميديا وأماكن وقوف الأفلام.', 'امسح')) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      if (key.startsWith('xt_recent_') ||
          key.startsWith('resume_') ||
          key == _kMediaRecentKey) {
        await prefs.remove(key);
      }
    }
    if (mounted) setState(() => _mediaRecent = 0);
    _snack('اتمسح آخر ما اتشاف ✅');
  }

  Future<void> _clearFavorites() async {
    if (!await _confirm('مسح المفضلة؟',
        'هيتمسح كل المفضلة: قنوات الشاشة الرئيسية ومفضلة كل البروفايلات.', 'امسح')) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      if (key == 'favorites' || key.startsWith('xt_favs_')) {
        await prefs.remove(key);
      }
    }
    _snack('اتمسحت المفضلة ✅');
  }

  Future<void> _updateLists() async {
    if (_updatingLists) return;
    setState(() {
      _updatingLists = true;
      _updateProgress = null;
    });
    final done = <String>[];
    // قائمة القنوات الأصلية من channels.json.
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final uri = Uri.parse(kRemoteChannelsUrl).replace(queryParameters: {
        't': DateTime.now().millisecondsSinceEpoch.toString(),
      });
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        final body = await response
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 20));
        final decoded = jsonDecode(body);
        final raw = decoded is Map ? decoded['channels'] : decoded;
        if (raw is List && raw.length >= 10) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_kCacheJsonKey, body);
          await prefs.setInt(
              _kCacheAtKey, DateTime.now().millisecondsSinceEpoch);
          final v = decoded is Map
              ? (decoded['version'] ?? '').toString()
              : '';
          if (v.isNotEmpty) await prefs.setString(_kCacheVersionKey, v);
          done.add('القنوات الأصلية');
        }
      }
    } catch (_) {}
    client.close(force: true);
    // القائمة الشغالة M3U/M3U8 من رابطها لو ليها رابط.
    M3uListEntry? active;
    for (final e in _lists) {
      if (e.id == _activeListId) active = e;
    }
    if (active != null && active.sourceUrl.isNotEmpty) {
      final activeEntry = active;
      try {
        var lastAt = DateTime.fromMillisecondsSinceEpoch(0);
        final fetched = await fetchM3uFromUrl(
          activeEntry.sourceUrl,
          preferredName: activeEntry.name,
          onProgress: (bytes, channels) {
            final now = DateTime.now();
            if (!mounted ||
                now.difference(lastAt).inMilliseconds < 250) {
              return;
            }
            lastAt = now;
            final mb = bytes > 0
                ? ' • ${(bytes / (1024 * 1024)).toStringAsFixed(1)} ميجا'
                : '';
            setState(() =>
                _updateProgress = 'بيحدّث ${activeEntry.name}… $channels قناة$mb');
          },
        );
        final updated = activeEntry.copyWith(
          text: '',
          source: fetched.source,
          atMs: DateTime.now().millisecondsSinceEpoch,
          epgUrl: fetched.epgUrl.isNotEmpty ? fetched.epgUrl : activeEntry.epgUrl,
          count: fetched.count,
          pendingTempPath: fetched.tempPath,
        );
        final lists = _lists
            .map((e) => e.id == updated.id ? updated : e)
            .toList();
        await saveM3uLists(lists, _activeListId);
        done.add('قائمة ${activeEntry.name} (${fetched.count})');
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _updatingLists = false;
      _updateProgress = null;
    });
    await _load();
    _snack(done.isEmpty
        ? 'التحديث ما وصلش، القوائم الحالية شغالة زي ما هي'
        : 'اتحدثت: ${done.join(' • ')} ✅');
  }

  Future<void> _checkAllSignals() async {
    if (!await _confirm(
        'فحص كل القنوات؟ 📶',
        'هيتفحص كل قنواتك الشغالة (الأصلية وقائمة M3U وحساب Xtream الشغال) بفحص خفيف متوازي محدود. على القوائم الكبيرة هياخد وقت وهيضغط على سيرفر الاشتراك، فبلاش أثناء المشاهدة لو اشتراكك خط واحد.',
        'افحص الكل')) {
      return;
    }
    final targets = <(String, Map<String, String>)>[];
    for (final ch in kEmbeddedChannels) {
      if (ch.playable) targets.add((ch.stream!, ch.headers));
    }
    try {
      final active = await activeM3uList();
      if (active != null) {
        for (final ch in await loadM3uChannels(active)) {
          if (ch.playable && ch.kind == 'live') {
            targets.add((ch.stream!, ch.headers));
          }
        }
      }
    } catch (_) {}
    try {
      XtreamAccount? account;
      for (final a in _accounts) {
        if (a.id == _activeAccountId) account = a;
      }
      if (account != null) {
        final client = XtreamClient(account.creds);
        for (final item in await client.items('live')) {
          targets.add((client.streamUrl(item), item.headers));
        }
      }
    } catch (_) {}
    if (!mounted) return;
    if (targets.isEmpty) {
      _snack('مفيش قنوات شغالة تتفحص لسه');
      return;
    }
    final queued = SignalChecker.instance.checkAll(targets);
    _snack('بدأ فحص $queued قناة 📶 النتيجة هتظهر على الكروت');
  }

  Future<void> _resetSettings() async {
    if (!await _confirm('إعادة ضبط الإعدادات؟',
        'هترجع إعدادات المشغل والشكل للافتراضي. الحسابات والقوائم والمفضلة مش هتتمسح.', 'رجّع الافتراضي')) {
      return;
    }
    await _set.reset();
    if (mounted) setState(() {});
    _snack('رجعت الإعدادات للافتراضي ✅');
  }

  // ---------- أجزاء الشاشة ----------
  Widget _section(String title, List<Widget> children) {
    return Card(
      color: kLuxSurface,
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: const Color(0xFF22C55E)),
          const SizedBox(width: 10),
          Expanded(
              child: Text(label,
                  style: const TextStyle(fontWeight: FontWeight.w700))),
          const SizedBox(width: 10),
          Flexible(
            child: Text(value,
                textAlign: TextAlign.end,
                style: const TextStyle(color: Colors.white70)),
          ),
        ],
      ),
    );
  }

  Widget _switchRow(String title, String subtitle, bool value,
      ValueChanged<bool> onChanged) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle, style: const TextStyle(color: Colors.white54)),
      value: value,
      onChanged: (v) async {
        onChanged(v);
        await _set.save();
        if (mounted) setState(() {});
      },
    );
  }

  Widget _choiceRow(String title, List<(String, String)> options,
      String current, ValueChanged<String> onPick) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final o in options)
                ChoiceChip(
                  label: Text(o.$2),
                  selected: current == o.$1,
                  onSelected: (_) async {
                    onPick(o.$1);
                    await _set.save();
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sliderRow(String title, double value, double min, double max,
      String label, ValueChanged<double> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: Text(title,
                      style: const TextStyle(fontWeight: FontWeight.w700))),
              Text(label, style: const TextStyle(color: Colors.white70)),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: (v) {
              onChanged(v);
              // إشعار إعادة البناء بمهلة: السلايدر ما يعيدش بناء
              // البرنامج كله مع كل حركة صغيرة.
              final now = DateTime.now();
              if (now.difference(_lastSliderRevision).inMilliseconds >=
                  90) {
                _lastSliderRevision = now;
                AppSettings.revision.value++;
              }
              setState(() {});
            },
            onChangeEnd: (_) => _set.save(),
          ),
        ],
      ),
    );
  }

  String get _platformName {
    if (kIsWeb) return 'ويب';
    if (Platform.isAndroid) return 'أندرويد 📱';
    if (Platform.isWindows) return 'ويندوز 🖥️';
    if (Platform.isIOS) return 'آيفون/آيباد';
    if (Platform.isMacOS) return 'ماك';
    if (Platform.isLinux) return 'لينكس';
    return Platform.operatingSystem;
  }

  String get _engineName {
    if (!kIsWeb && Platform.isWindows) {
      return 'fvp (FFmpeg) — تسريع D3D11/NVDEC لو متاح';
    }
    if (!kIsWeb && Platform.isAndroid) {
      return 'ExoPlayer (مشغل أندرويد) عبر video_player';
    }
    return 'مشغل الجهاز عبر video_player';
  }

  String get _formatsText {
    if (!kIsWeb && Platform.isWindows) {
      return 'HLS ‏(.m3u8) • TS • MP4 • MKV • AVI • MOV • MP3/AAC/FLAC — بمحرك FFmpeg';
    }
    return 'HLS ‏(.m3u8) • DASH ‏(.mpd) • TS مباشر • MP4 • MP3/AAC — وMKV/AVI/MOV حسب كودك الجهاز';
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final activeAccount = _accounts
        .where((a) => a.id == _activeAccountId)
        .cast<XtreamAccount?>()
        .firstWhere((a) => a != null, orElse: () => null);
    final activeList = _lists
        .where((e) => e.id == _activeListId)
        .cast<M3uListEntry?>()
        .firstWhere((e) => e != null, orElse: () => null);
    final originalPlayable =
        kEmbeddedChannels.where((c) => c.playable).length;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kLuxBg,
        title: const Text('الإعدادات ⚙️'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _WatermarkBackground(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                    14, 14, 14, 24 + mq.viewPadding.bottom),
                children: [
                  // ----- الحسابات الشغالة -----
                  _section('الحسابات الشغالة 📡', [
                    const Text('حسابات IPTV (Xtream)',
                        style: TextStyle(
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF22C55E))),
                    if (_accounts.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('لسه مفيش حسابات Xtream محفوظة.',
                            style: TextStyle(color: Colors.white60)),
                      ),
                    for (final a in _accounts)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                            a.id == _activeAccountId
                                ? Icons.check_circle
                                : Icons.satellite_alt,
                            color: const Color(0xFF22C55E)),
                        title: Text(a.name,
                            style:
                                const TextStyle(fontWeight: FontWeight.w900)),
                        subtitle: Text(
                          '${a.id == _activeAccountId ? 'شغال دلوقتي ✅ • ' : ''}${a.server}'
                          '${a.expiry == null || a.expiry!.isEmpty ? '' : ' • الاشتراك لحد ${a.expiry}'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: PopupMenuButton<String>(
                          tooltip: 'خيارات الحساب',
                          onSelected: (v) {
                            if (v == 'activate') _activateAccount(a);
                            if (v == 'edit') _addOrEditAccount(a);
                            if (v == 'delete') _deleteAccount(a);
                          },
                          itemBuilder: (_) => <PopupMenuEntry<String>>[
                            if (a.id != _activeAccountId)
                              const PopupMenuItem<String>(
                                  value: 'activate',
                                  child: Text('▶️ شغّل الحساب ده')),
                            const PopupMenuItem<String>(
                                value: 'edit',
                                child: Text('✏️ تعديل الحساب')),
                            const PopupMenuItem<String>(
                                value: 'delete',
                                child: Text('🗑️ حذف الحساب')),
                          ],
                        ),
                        onTap: a.id == _activeAccountId
                            ? null
                            : () => _activateAccount(a),
                      ),
                    FilledButton.icon(
                      onPressed: () => _addOrEditAccount(),
                      icon: const Icon(Icons.add),
                      label: const Text('حساب Xtream جديد'),
                    ),
                    const Divider(height: 28),
                    const Text('قوائم M3U / M3U8',
                        style: TextStyle(
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF22C55E))),
                    if (_lists.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('لسه مفيش قوائم M3U/M3U8 محفوظة.',
                            style: TextStyle(color: Colors.white60)),
                      ),
                    for (final e in _lists)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                            e.id == _activeListId
                                ? Icons.check_circle
                                : Icons.folder_open,
                            color: const Color(0xFF22C55E)),
                        title: Text(e.name,
                            style:
                                const TextStyle(fontWeight: FontWeight.w900)),
                        subtitle: Text(
                          '${e.id == _activeListId ? 'شغالة دلوقتي ✅ • ' : ''}'
                          '${e.channelCount} قناة/محتوى'
                          '${e.source.isEmpty ? '' : ' • ${e.source}'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: PopupMenuButton<String>(
                          tooltip: 'خيارات القائمة',
                          onSelected: (v) {
                            if (v == 'activate') _activateList(e);
                            if (v == 'manage') _openM3uLists();
                            if (v == 'delete') _deleteList(e);
                          },
                          itemBuilder: (_) => <PopupMenuEntry<String>>[
                            if (e.id != _activeListId)
                              const PopupMenuItem<String>(
                                  value: 'activate',
                                  child: Text('▶️ شغّل القائمة دي')),
                            const PopupMenuItem<String>(
                                value: 'manage',
                                child: Text('🔄 تعديل/تحديث المحتوى')),
                            const PopupMenuItem<String>(
                                value: 'delete',
                                child: Text('🗑️ حذف القائمة')),
                          ],
                        ),
                        onTap: e.id == _activeListId
                            ? null
                            : () => _activateList(e),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: _openM3uLists,
                      icon: const Icon(Icons.folder_open),
                      label: const Text('إضافة/إدارة قوائم M3U/M3U8 📂'),
                    ),
                  ]),
                  // ----- الجهاز والمشغلات -----
                  _section('الجهاز والمشغلات 🖥️', [
                    _infoRow(Icons.devices, 'المنصة', _platformName),
                    _infoRow(
                        Icons.info_outline,
                        'نظام التشغيل',
                        kIsWeb
                            ? 'ويب'
                            : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'),
                    _infoRow(Icons.aspect_ratio, 'مقاس الشاشة',
                        '${size.width.round()}×${size.height.round()} • كثافة ${mq.devicePixelRatio.toStringAsFixed(1)}x • ${size.width >= size.height ? 'عرضي' : 'طولي'}'),
                    if (!kIsWeb)
                      _infoRow(Icons.memory, 'أنوية المعالج',
                          '${Platform.numberOfProcessors}'),
                    if (!kIsWeb && Platform.isAndroid)
                      _infoRow(
                          Icons.phone_android,
                          'إصدار أندرويد والرام',
                          DeviceProfile.current.sdkInt == 0
                              ? 'غير معروف • الحد الأدنى أندرويد 5.0'
                              : 'أندرويد ${DeviceProfile.current.release} (API ${DeviceProfile.current.sdkInt})'
                                  '${DeviceProfile.current.totalMemMb > 0 ? ' • رام ${(DeviceProfile.current.totalMemMb / 1024).toStringAsFixed(1)} جيجا' : ''}'
                                  '${DeviceProfile.current.lowRam ? ' • جهاز رام قليلة' : ''}'),
                    if (!kIsWeb && Platform.isAndroid)
                      _infoRow(
                          Icons.movie_filter,
                          'كودكات الجهاز',
                          'H.264 ${DeviceProfile.current.h264 ? '✅' : '❌'} • '
                              'HEVC/H.265 ${DeviceProfile.current.hevc ? '✅' : '❌'} • '
                              'AAC ${DeviceProfile.current.aac ? '✅' : '❌'}'),
                    _infoRow(Icons.play_circle_fill, 'محرك التشغيل الشغال',
                        _engineName),
                    _infoRow(Icons.movie, 'الصيغ المدعومة', _formatsText),
                    _infoRow(Icons.language, 'البروتوكولات',
                        'HTTP/HTTPS • HLS • Xtream Codes API • ملفات M3U/M3U8 • دليل EPG ‏(XMLTV) • ملفات من الجهاز'),
                    const Divider(height: 24),
                    const Text('حالة المصادر الشغالة',
                        style: TextStyle(
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF22C55E))),
                    _infoRow(
                        Icons.satellite_alt,
                        'Xtream IPTV',
                        _accounts.isEmpty
                            ? 'مش مضاف'
                            : '${_accounts.length} حساب • الشغال: ${activeAccount?.name ?? '-'}'
                                '${activeAccount?.expiry == null || activeAccount!.expiry!.isEmpty ? '' : ' • لحد ${activeAccount.expiry}'}'),
                    _infoRow(
                        Icons.folder_open,
                        'M3U / M3U8',
                        _lists.isEmpty
                            ? 'مش مضاف'
                            : '${_lists.length} قائمة • الشغالة: ${activeList?.name ?? '-'} • ${activeList?.channelCount ?? 0} قناة/محتوى'),
                    _infoRow(Icons.live_tv, 'القنوات الأصلية',
                        '${kEmbeddedChannels.length} قناة • $originalPlayable بث رسمي مباشر • الباقي بتردده'),
                    _infoRow(Icons.folder, 'ميديا الجهاز',
                        'تشغيل ملف/رابط مباشر • $_mediaRecent رابط محفوظ في آخر ميديا'),
                    _infoRow(Icons.person, 'البروفايل الشغال',
                        '$_profile${_kidsOn ? ' • وضع الأطفال شغال 🧒' : ''}'),
                  ]),
                  // ----- المشغل -----
                  _section('تشغيل الفيديو والاستريم واللايف ▶️📡', [
                    _switchRow('الشاشة تفضل منورة',
                        'ما تطفيش طول ما القناة أو الفيلم شغال',
                        _set.keepScreenOn, (v) => _set.keepScreenOn = v),
                    _switchRow('مؤشر إشارة القنوات 📶',
                        'شرطات زي شبكة الهاتف على كل قناة: أخضر كامل للسريعة فعلًا، أصفر متوسطة، أحمر بطيئة أو مش شغالة، مع زمن الاستجابة. فحص خفيف للظاهر بس.',
                        _set.signalCheck, (v) {
                      _set.signalCheck = v;
                      if (!v) SignalChecker.instance.clear();
                    }),
                    ValueListenableBuilder<int>(
                      valueListenable: SignalChecker.revision,
                      builder: (context, _, __) {
                        final pending = SignalChecker.instance.pendingCount;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: OutlinedButton.icon(
                            onPressed:
                                pending > 0 ? null : _checkAllSignals,
                            icon: const Icon(Icons.network_check),
                            label: Text(pending > 0
                                ? 'بيفحص القنوات… فاضل $pending'
                                : 'فحص كل القنوات 📶'),
                          ),
                        );
                      },
                    ),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 6),
                      child: Text(
                        'فحص الكل اختياري: بياخد وقت على القوائم الكبيرة وبيضغط على سيرفر الاشتراك، فبلاش أثناء المشاهدة لو اشتراكك خط واحد. الفحص نفسه خفيف ومتوازي محدود وبيقفل فورًا.',
                        style: TextStyle(color: Colors.white54, height: 1.5),
                      ),
                    ),
                    _switchRow('التسخين المسبق وتبديل قنوات سريع ⚡',
                        'يجهّز القناة اللي بعدها وقبلها في الخلفية (بيقف لوحده على الجهاز الضعيف)',
                        _set.fastZap, (v) => _set.fastZap = v),
                    _choiceRow(
                        'وضع الأجهزة القديمة/الضعيفة 📱',
                        const [
                          ('auto', 'تلقائي حسب الجهاز'),
                          ('on', 'شغال دايمًا'),
                          ('off', 'مقفول'),
                        ],
                        _set.legacyMode, (v) {
                      _set.legacyMode = v;
                      applyLegacyImageCache(clear: true);
                    }),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        legacyDeviceActive
                            ? 'الوضع شغال دلوقتي: أقل جودة HLS من الأول، تسخين القنوات واقف، كاش صور أصغر، وبدائل MP4 أخف عند الفشل. الحد الأدنى أندرويد 5.0.'
                            : 'الوضع مقفول دلوقتي. الحد الأدنى للبرنامج أندرويد 5.0، وMP4 بيشتغل أحسن على القديم بكودك H.264/AAC وجودة 720p أو أقل.',
                        style: const TextStyle(
                            color: Colors.white54, height: 1.5),
                      ),
                    ),
                    _switchRow('آخر قناة ترجع عند الفتح',
                        'يفتح آخر قناة كنت عليها لوحده أول ما البرنامج يفتح',
                        _set.resumeLastChannel,
                        (v) => _set.resumeLastChannel = v),
                    _switchRow('إعادة اتصال تلقائية',
                        'لو البث فصل أو علّق يرجع لوحده',
                        _set.autoReconnect, (v) => _set.autoReconnect = v),
                    _sliderRow(
                        'عدد محاولات إعادة الاتصال',
                        _set.reconnectAttempts.toDouble(),
                        0,
                        10,
                        '${_set.reconnectAttempts}',
                        (v) => _set.reconnectAttempts = v.round()),
                    _choiceRow(
                        'الصيغة المفضلة للفيديو واللايف',
                        const [
                          ('auto', 'تلقائي'),
                          ('mp4', 'MP4 (أنسب للقديم)'),
                          ('m3u8', 'M3U8 ‏(HLS)'),
                          ('ts', 'TS'),
                        ],
                        _set.streamFormat,
                        (v) => _set.streamFormat = v),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 6),
                      child: Text(
                        'MP4 بكودك H.264 وصوت AAC هو الأنسب للأجهزة القديمة. اختيارك هنا بيخلي البرنامج يجرّب الصيغة دي الأول وباقي الصيغ احتياطي لو فشلت.',
                        style: TextStyle(color: Colors.white54, height: 1.5),
                      ),
                    ),
                    _choiceRow(
                        'حجم البفر ومهلة البدء',
                        const [
                          ('small', 'صغير (بدء/فشل سريع)'),
                          ('auto', 'تلقائي'),
                          ('large', 'كبير (صبر أطول)'),
                        ],
                        _set.bufferMode,
                        (v) => _set.bufferMode = v),
                    _switchRow('ملء الشاشة التلقائي ⛶',
                        'المشغل يفتح ملء الشاشة وعرضي على طول',
                        _set.autoFullscreen,
                        (v) => _set.autoFullscreen = v),
                    _switchRow('صورة داخل صورة تلقائيًا 🖼️',
                        'لما تطلع من البرنامج والقناة شغالة تفضل في شباك صغير فوق الشاشة، ودوس عليها ترجع كبيرة وتكمل من غير تحميل. أندرويد 8 أو أحدث.',
                        _set.pipAuto, (v) => _set.pipAuto = v),
                    if (DeviceProfile.current.sdkInt > 0 &&
                        DeviceProfile.current.sdkInt < 26)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 6),
                        child: Text(
                          'جهازك أندرويد أقل من 8، فصورة داخل صورة مش متاحة عليه. البرنامج نفسه بيشتغل عادي من أندرويد 5.',
                          style: TextStyle(
                              color: Colors.white54, height: 1.5),
                        ),
                      ),
                    _choiceRow(
                        'الجودة الافتراضية',
                        const [
                          ('auto', 'تلقائي حسب النت'),
                          ('highest', 'أعلى جودة'),
                          ('lowest', 'أقل جودة'),
                        ],
                        _set.defaultQuality,
                        (v) => _set.defaultQuality = v),
                    _switchRow('لوجو وترمارك في المشغل',
                        'علامة خفيفة في ركن البث وخلفية الشاشات',
                        _set.watermarkOn, (v) => _set.watermarkOn = v),
                    if (_set.watermarkOn) ...[
                      _sliderRow(
                          'شفافية اللوجو',
                          _set.watermarkOpacity,
                          0.05,
                          0.9,
                          '${(_set.watermarkOpacity * 100).round()}%',
                          (v) => _set.watermarkOpacity = v),
                      _sliderRow(
                          'حجم اللوجو',
                          _set.watermarkScale,
                          0.5,
                          1.8,
                          '${(_set.watermarkScale * 100).round()}%',
                          (v) => _set.watermarkScale = v),
                    ],
                  ]),
                  // ----- الشكل -----
                  _section('الشكل واللغة 🎨', [
                    _choiceRow(
                        'ثيم الألوان',
                        const [
                          ('midnight', 'ليلي 🌙'),
                          ('emerald', 'زمردي 💚'),
                          ('royal', 'ملكي 💜'),
                          ('sunset', 'غروب 🧡'),
                          ('mono', 'أبيض وأسود 🖤'),
                        ],
                        _set.themeName,
                        (v) => _set.themeName = v),
                    _switchRow('وضع التلفزيون والريموت 📺',
                        'خط أكبر وتركيز ريموت واضح للشاشات الكبيرة',
                        _set.tvMode, (v) => _set.tvMode = v),
                    _sliderRow('حجم الخط', _set.fontScale, 0.85, 1.3,
                        '${(_set.fontScale * 100).round()}%',
                        (v) => _set.fontScale = v),
                    _choiceRow(
                        'حجم كروت الشبكة',
                        const [
                          ('-1', 'كروت أكبر'),
                          ('0', 'عادي'),
                          ('1', 'كروت أصغر'),
                        ],
                        '${_set.gridDelta}',
                        (v) => _set.gridDelta = int.tryParse(v) ?? 0),
                    _choiceRow(
                        'اتجاه الواجهة',
                        const [
                          ('rtl', 'عربي (يمين لشمال)'),
                          ('ltr', 'English direction'),
                        ],
                        _set.rtl ? 'rtl' : 'ltr',
                        (v) => _set.rtl = v == 'rtl'),
                    _switchRow('تحديث القنوات تلقائيًا',
                        'قائمة القنوات الأصلية تتحدث عند الفتح وكل ٦ ساعات',
                        _set.autoUpdateChannels,
                        (v) => _set.autoUpdateChannels = v),
                  ]),
                  // ----- البروفايلات والأطفال -----
                  _section('البروفايلات ووضع الأطفال 👤', [
                    for (final name in _profiles)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                            name == _profile
                                ? Icons.check_circle
                                : Icons.account_circle,
                            color: const Color(0xFF22C55E)),
                        title: Text(name,
                            style:
                                const TextStyle(fontWeight: FontWeight.w900)),
                        subtitle: Text(name == _profile
                            ? 'الشغال دلوقتي ✅'
                            : 'مفضلة وآخر ما اتشاف لوحده'),
                        trailing: IconButton(
                          tooltip: 'حذف البروفايل',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _deleteProfile(name),
                        ),
                        onTap: name == _profile
                            ? null
                            : () => _switchProfile(name),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: _addProfile,
                      icon: const Icon(Icons.person_add),
                      label: const Text('بروفايل جديد'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('وضع الأطفال 🧒',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: const Text(
                          'محتوى الأطفال بس، والقفل برقم سري ٤ أرقام',
                          style: TextStyle(color: Colors.white54)),
                      value: _kidsOn,
                      onChanged: _toggleKids,
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.pin),
                      title: Text(_hasPin
                          ? 'تغيير الرقم السري'
                          : 'حط رقم سري لوضع الأطفال'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: _changePin,
                    ),
                  ]),
                  // ----- البيانات والبرنامج -----
                  _section('البيانات والبرنامج ℹ️', [
                    _infoRow(Icons.apps, 'البرنامج', 'Smakovic TV 📺'),
                    _infoRow(Icons.tag, 'النسخة', kAppVersion),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _updatingLists ? null : _updateLists,
                      icon: _updatingLists
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2.4),
                            )
                          : const Icon(Icons.refresh),
                      label: Text(_updateProgress ?? 'تحديث القوائم دلوقتي 🔄'),
                    ),
                    if (_updatingLists) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(
                        color: Color(0xFF22C55E),
                        backgroundColor: kLuxBg,
                      ),
                    ],
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _clearRecent,
                      icon: const Icon(Icons.history),
                      label: const Text('مسح آخر ما اتشاف'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _clearFavorites,
                      icon: const Icon(Icons.star_border),
                      label: const Text('مسح المفضلة'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _resetSettings,
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('إعادة ضبط الإعدادات'),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text(
                        'الحسابات والقوائم والإعدادات كلها محفوظة على جهازك بس. البرنامج مفيهوش أي سيرفر أو حساب جاهز.',
                        style: TextStyle(color: Colors.white54, height: 1.5),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
    );
  }
}


// ===== مباريات اليوم ⚽ =====
// قائمة مباريات اليوم من مصدر مجاني من غير مفتاح مدفوع، وبتتحدث
// كل يوم لوحدها (الكاش مربوط بتاريخ اليوم) وفيه تحديث يدوي.
// المصدر الأساسي: لوحات نتائج ESPN العامة (من غير مفتاح ولا حساب)،
// ولو وقعت بنرجع لـ TheSportsDB المجاني. المواعيد بتتعرض بالتوقيت
// المحلي للجهاز. ملحوظة بصراحة: مصدر ESPN العام غير رسمي وممكن
// يتغير من غير إشعار، عشان كده فيه مصدر احتياطي ورسالة خطأ واضحة.

class _MatchItem {
  final String league;
  final String home;
  final String away;
  final String homeLogo;
  final String awayLogo;
  final String venue;
  final String state; // pre | in | post | other
  final String statusText;
  final String homeScore;
  final String awayScore;
  final DateTime kickoff; // بالتوقيت المحلي
  const _MatchItem({
    required this.league,
    required this.home,
    required this.away,
    this.homeLogo = '',
    this.awayLogo = '',
    this.venue = '',
    required this.state,
    required this.statusText,
    this.homeScore = '',
    this.awayScore = '',
    required this.kickoff,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'league': league,
        'home': home,
        'away': away,
        'homeLogo': homeLogo,
        'awayLogo': awayLogo,
        'venue': venue,
        'state': state,
        'statusText': statusText,
        'homeScore': homeScore,
        'awayScore': awayScore,
        'kickoff': kickoff.toIso8601String(),
      };

  static _MatchItem? fromJson(Object? v) {
    if (v is! Map) return null;
    final kickoff = DateTime.tryParse((v['kickoff'] ?? '').toString());
    final home = (v['home'] ?? '').toString().trim();
    final away = (v['away'] ?? '').toString().trim();
    if (kickoff == null || home.isEmpty || away.isEmpty) return null;
    return _MatchItem(
      league: (v['league'] ?? 'مباريات').toString(),
      home: home,
      away: away,
      homeLogo: (v['homeLogo'] ?? '').toString(),
      awayLogo: (v['awayLogo'] ?? '').toString(),
      venue: (v['venue'] ?? '').toString(),
      state: (v['state'] ?? 'pre').toString(),
      statusText: (v['statusText'] ?? '').toString(),
      homeScore: (v['homeScore'] ?? '').toString(),
      awayScore: (v['awayScore'] ?? '').toString(),
      kickoff: kickoff,
    );
  }
}

/// الدوريات اللي بنجيب مبارياتها: كود ESPN + الاسم بالعربي.
const List<List<String>> _kMatchLeagues = <List<String>>[
  <String>['eng.1', 'الدوري الإنجليزي'],
  <String>['esp.1', 'الدوري الإسباني'],
  <String>['ger.1', 'الدوري الألماني'],
  <String>['ita.1', 'الدوري الإيطالي'],
  <String>['fra.1', 'الدوري الفرنسي'],
  <String>['uefa.champions', 'دوري أبطال أوروبا'],
  <String>['uefa.europa', 'الدوري الأوروبي'],
  <String>['egy.1', 'الدوري المصري'],
  <String>['sau.1', 'الدوري السعودي'],
  <String>['mar.1', 'الدوري المغربي'],
  <String>['qat.1', 'الدوري القطري'],
  <String>['tur.1', 'الدوري التركي'],
  <String>['ned.1', 'الدوري الهولندي'],
  <String>['por.1', 'الدوري البرتغالي'],
  <String>['fifa.world', 'كأس العالم'],
];

String _matchDateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

Future<Object?> _matchGetJson(Uri uri) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'SmakovicTV/$kAppVersion';
  try {
    final req = await client.getUrl(uri).timeout(
          const Duration(seconds: 12),
        );
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final res = await req.close().timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      try {
        await res.drain<void>();
      } catch (_) {}
      throw HttpException('HTTP ${res.statusCode}');
    }
    final body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 15));
    return jsonDecode(body);
  } finally {
    client.close(force: true);
  }
}

String _matchStatusArabic(String state, String description, String detail) {
  final d = description.toLowerCase();
  if (d.contains('postpon')) return 'مؤجلة ⏸️';
  if (d.contains('cancel')) return 'ملغية ❌';
  if (state == 'in') {
    return detail.trim().isEmpty ? 'مباشر 🔴' : 'مباشر 🔴 $detail';
  }
  if (state == 'post') return 'انتهت ✅';
  if (state == 'pre') return 'لم تبدأ 🕐';
  return description.trim().isEmpty ? 'لم تبدأ 🕐' : description;
}

/// مباريات دوري واحد من ESPN ليومين بيغطوا اليوم المحلي كله،
/// وبعدين بنفلتر على تاريخ الجهاز المحلي بالظبط.
Future<List<_MatchItem>> _fetchEspnLeague(
    String slug, String leagueName, List<String> dates, DateTime today) async {
  final out = <_MatchItem>[];
  for (final date in dates) {
    final uri = Uri.parse(
        'https://site.api.espn.com/apis/site/v2/sports/soccer/$slug/scoreboard?dates=$date&limit=100');
    final data = await _matchGetJson(uri);
    if (data is! Map) continue;
    final events = data['events'];
    if (events is! List) continue;
    for (final raw in events) {
      if (raw is! Map) continue;
      final kickoffUtc = DateTime.tryParse((raw['date'] ?? '').toString());
      if (kickoffUtc == null) continue;
      final kickoff = kickoffUtc.toLocal();
      if (kickoff.year != today.year ||
          kickoff.month != today.month ||
          kickoff.day != today.day) {
        continue;
      }
      final comps = raw['competitions'];
      if (comps is! List || comps.isEmpty || comps.first is! Map) continue;
      final comp = comps.first as Map;
      final competitors = comp['competitors'];
      if (competitors is! List || competitors.length < 2) continue;
      Map? homeC;
      Map? awayC;
      for (final c in competitors) {
        if (c is! Map) continue;
        if (c['homeAway'] == 'home') homeC = c;
        if (c['homeAway'] == 'away') awayC = c;
      }
      homeC ??= competitors[0] is Map ? competitors[0] as Map : null;
      awayC ??= competitors[1] is Map ? competitors[1] as Map : null;
      if (homeC == null || awayC == null) continue;
      String teamName(Map c) {
        final team = c['team'];
        if (team is! Map) return '';
        final name = (team['displayName'] ?? '').toString().trim();
        if (name.isNotEmpty) return name;
        return (team['shortDisplayName'] ?? '').toString().trim();
      }

      String teamLogo(Map c) {
        final team = c['team'];
        if (team is! Map) return '';
        return (team['logo'] ?? '').toString().trim();
      }

      final home = teamName(homeC);
      final away = teamName(awayC);
      if (home.isEmpty || away.isEmpty) continue;
      var state = 'pre';
      var description = '';
      var detail = '';
      final status = raw['status'];
      if (status is Map && status['type'] is Map) {
        final type = status['type'] as Map;
        state = (type['state'] ?? 'pre').toString();
        description = (type['description'] ?? '').toString();
        detail = (type['shortDetail'] ?? type['detail'] ?? '').toString();
      }
      var venue = '';
      if (comp['venue'] is Map) {
        venue = ((comp['venue'] as Map)['fullName'] ?? '').toString().trim();
      }
      out.add(_MatchItem(
        league: leagueName,
        home: home,
        away: away,
        homeLogo: teamLogo(homeC),
        awayLogo: teamLogo(awayC),
        venue: venue,
        state: state,
        statusText: _matchStatusArabic(state, description, detail),
        homeScore: (homeC['score'] ?? '').toString().trim(),
        awayScore: (awayC['score'] ?? '').toString().trim(),
        kickoff: kickoff,
      ));
    }
  }
  return out;
}

/// احتياطي مجاني: TheSportsDB بمفتاحه المجاني العام (123).
Future<List<_MatchItem>> _fetchSportsDbFallback(DateTime today) async {
  final startUtc = DateTime(today.year, today.month, today.day).toUtc();
  final endUtc = startUtc.add(const Duration(days: 1));
  final dates = <String>{
    _matchDateKey(startUtc),
    _matchDateKey(endUtc.subtract(const Duration(seconds: 1))),
  };
  final out = <_MatchItem>[];
  for (final date in dates) {
    final uri = Uri.parse(
        'https://www.thesportsdb.com/api/v1/json/123/eventsday.php?d=$date&s=Soccer');
    final data = await _matchGetJson(uri);
    if (data is! Map) continue;
    final events = data['events'];
    if (events is! List) continue;
    for (final raw in events) {
      if (raw is! Map) continue;
      var ts = (raw['strTimestamp'] ?? '').toString().trim();
      if (ts.isEmpty) {
        final d = (raw['dateEvent'] ?? '').toString().trim();
        final t = (raw['strTime'] ?? '').toString().trim();
        if (d.isEmpty) continue;
        ts = t.isEmpty ? d : '${d}T$t';
      }
      if (!ts.endsWith('Z')) ts = '${ts}Z';
      final kickoffUtc = DateTime.tryParse(ts);
      if (kickoffUtc == null) continue;
      final kickoff = kickoffUtc.toLocal();
      if (kickoff.year != today.year ||
          kickoff.month != today.month ||
          kickoff.day != today.day) {
        continue;
      }
      final home = (raw['strHomeTeam'] ?? '').toString().trim();
      final away = (raw['strAwayTeam'] ?? '').toString().trim();
      if (home.isEmpty || away.isEmpty) continue;
      final homeScore = (raw['intHomeScore'] ?? '').toString().trim();
      final awayScore = (raw['intAwayScore'] ?? '').toString().trim();
      final statusRaw = (raw['strStatus'] ?? '').toString().trim();
      final finished = statusRaw.toUpperCase() == 'FT' ||
          statusRaw.toLowerCase().contains('finish');
      final started = homeScore.isNotEmpty && awayScore.isNotEmpty;
      out.add(_MatchItem(
        league: (raw['strLeague'] ?? 'مباريات').toString().trim(),
        home: home,
        away: away,
        homeLogo: (raw['strHomeTeamBadge'] ?? '').toString().trim(),
        awayLogo: (raw['strAwayTeamBadge'] ?? '').toString().trim(),
        venue: (raw['strVenue'] ?? '').toString().trim(),
        state: finished ? 'post' : (started ? 'in' : 'pre'),
        statusText: finished
            ? 'انتهت ✅'
            : (started ? 'مباشر 🔴' : 'لم تبدأ 🕐'),
        homeScore: homeScore,
        awayScore: awayScore,
        kickoff: kickoff,
      ));
    }
  }
  return out;
}

Future<List<_MatchItem>> _fetchMatchesToday(DateTime today) async {
  // يوم ESPN بيتحسب بتوقيت شرق أمريكا تقريبًا، فبنجيب اليومين اللي
  // بيغطوا بداية ونهاية اليوم المحلي وبنفلتر محليًا بعد كده.
  final startUtc = DateTime(today.year, today.month, today.day).toUtc();
  final endUtc = startUtc.add(const Duration(days: 1));
  String espnDate(DateTime utc) {
    final et = utc.subtract(const Duration(hours: 5));
    return '${et.year.toString().padLeft(4, '0')}'
        '${et.month.toString().padLeft(2, '0')}'
        '${et.day.toString().padLeft(2, '0')}';
  }

  final dates = <String>{
    espnDate(startUtc),
    espnDate(endUtc.subtract(const Duration(seconds: 1))),
  }.toList();

  final results = await Future.wait<List<_MatchItem>>(
    _kMatchLeagues.map((league) async {
      try {
        return await _fetchEspnLeague(league[0], league[1], dates, today);
      } catch (_) {
        return const <_MatchItem>[];
      }
    }),
  );
  final seen = <String>{};
  final matches = <_MatchItem>[];
  for (final list in results) {
    for (final m in list) {
      final key =
          '${m.league}|${m.home}|${m.away}|${m.kickoff.toIso8601String()}';
      if (seen.add(key)) matches.add(m);
    }
  }
  if (matches.isNotEmpty) return matches;
  // ESPN ما ردش أو مفيش مباريات في الدوريات دي: جرّب الاحتياطي.
  // لو الاحتياطي كمان فشل، الخطأ هيطلع لفوق ويتعرض بوضوح.
  final fallback = await _fetchSportsDbFallback(today);
  final seenFb = <String>{};
  return fallback.where((m) {
    final key =
        '${m.league}|${m.home}|${m.away}|${m.kickoff.toIso8601String()}';
    return seenFb.add(key);
  }).toList();
}

class MatchesTodayPage extends StatefulWidget {
  const MatchesTodayPage({super.key});
  @override
  State<MatchesTodayPage> createState() => _MatchesTodayPageState();
}

class _MatchesTodayPageState extends State<MatchesTodayPage> {
  List<_MatchItem> _matches = const <_MatchItem>[];
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  DateTime? _updatedAt;
  String _filter = 'all'; // all | live | upcoming | finished
  Timer? _timer;

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    _load();
    // لو الشاشة فضلت مفتوحة: تحديث كل ٥ دقايق لو البيانات قدمت،
    // ويوم جديد يعني قائمة جديدة لوحدها.
    _timer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (!mounted || _refreshing) return;
      final stale = _updatedAt == null ||
          DateTime.now().difference(_updatedAt!) >
              const Duration(minutes: 20);
      final newDay = _updatedAt != null &&
          _matchDateKey(_updatedAt!) != _matchDateKey(DateTime.now());
      if (stale || newDay) _load(manual: true, silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool manual = false, bool silent = false}) async {
    if (_refreshing) return;
    final today = _today;
    final todayKey = _matchDateKey(today);
    // الكاش مربوط بتاريخ اليوم: أول فتح في يوم جديد بيجيب قائمة جديدة.
    if (!manual) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString('matches_cache_date') == todayKey) {
          final raw = prefs.getString('matches_cache_json') ?? '';
          final atMs = prefs.getInt('matches_cache_at') ?? 0;
          if (raw.isNotEmpty && atMs > 0) {
            final decoded = jsonDecode(raw);
            if (decoded is List) {
              final cached = decoded
                  .map(_MatchItem.fromJson)
                  .whereType<_MatchItem>()
                  .toList();
              final at = DateTime.fromMillisecondsSinceEpoch(atMs);
              if (mounted) {
                setState(() {
                  _matches = cached;
                  _updatedAt = at;
                  _loading = false;
                });
              }
              if (DateTime.now().difference(at) <
                  const Duration(minutes: 20)) {
                return;
              }
            }
          }
        }
      } catch (_) {
        // كاش بايظ ما يوقفش الشاشة، هنجيب من النت.
      }
    }
    if (mounted) {
      setState(() {
        _refreshing = true;
        if (_matches.isEmpty && !silent) _loading = true;
        _error = null;
      });
    }
    try {
      final matches = await _fetchMatchesToday(today);
      matches.sort((a, b) {
        final byTime = a.kickoff.compareTo(b.kickoff);
        if (byTime != 0) return byTime;
        return a.league.compareTo(b.league);
      });
      final now = DateTime.now();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('matches_cache_date', todayKey);
        await prefs.setInt('matches_cache_at', now.millisecondsSinceEpoch);
        await prefs.setString('matches_cache_json',
            jsonEncode(matches.map((m) => m.toJson()).toList()));
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _matches = matches;
        _updatedAt = now;
        _loading = false;
        _refreshing = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = _matches.isEmpty
            ? 'ما قدرناش نجيب مباريات اليوم دلوقتي ⚠️\nاتأكد إن النت شغال وجرّب تحديث تاني.'
            : 'التحديث فشل ⚠️ دي آخر قائمة محفوظة، جرّب تحديث تاني.';
      });
    }
  }

  String _timeText(DateTime d) {
    final hour12 = ((d.hour + 11) % 12) + 1;
    final minute = d.minute.toString().padLeft(2, '0');
    return '$hour12:$minute ${d.hour < 12 ? 'ص' : 'م'}';
  }

  String _dateText(DateTime d) {
    const days = <String>[
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
      'الأحد',
    ];
    const months = <String>[
      'يناير',
      'فبراير',
      'مارس',
      'أبريل',
      'مايو',
      'يونيو',
      'يوليو',
      'أغسطس',
      'سبتمبر',
      'أكتوبر',
      'نوفمبر',
      'ديسمبر',
    ];
    return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]} ${d.year}';
  }

  List<_MatchItem> get _visible {
    switch (_filter) {
      case 'live':
        return _matches.where((m) => m.state == 'in').toList();
      case 'upcoming':
        return _matches.where((m) => m.state == 'pre').toList();
      case 'finished':
        return _matches.where((m) => m.state == 'post').toList();
      default:
        return _matches;
    }
  }

  Widget _teamLogo(String url) {
    if (url.isEmpty) {
      return const Icon(Icons.shield_outlined, size: 30, color: kGold);
    }
    return Image.network(
      url,
      width: 34,
      height: 34,
      cacheWidth: 102,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) =>
          const Icon(Icons.shield_outlined, size: 30, color: kGold),
    );
  }

  Widget _matchCard(_MatchItem m) {
    final showScore = m.state != 'pre' &&
        m.homeScore.isNotEmpty &&
        m.awayScore.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: kLuxSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
            color: m.state == 'in' ? Colors.redAccent : kLuxBorder),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  children: [
                    _teamLogo(m.homeLogo),
                    const SizedBox(height: 6),
                    Text(m.home,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 14)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Column(
                  children: [
                    Text(
                      showScore
                          ? '${m.homeScore} - ${m.awayScore}'
                          : _timeText(m.kickoff),
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: showScore ? 22 : 18,
                        color: m.state == 'in' ? Colors.redAccent : kGoldLight,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(m.statusText,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12)),
                    if (showScore)
                      Text(_timeText(m.kickoff),
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 11)),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    _teamLogo(m.awayLogo),
                    const SizedBox(height: 6),
                    Text(m.away,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 14)),
                  ],
                ),
              ),
            ],
          ),
          if (m.venue.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('🏟️ ${m.venue}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    // تجميع حسب الدوري مع الحفاظ على ترتيب الدوريات المعروفة.
    final leagueOrder = _kMatchLeagues.map((l) => l[1]).toList();
    final groups = <String, List<_MatchItem>>{};
    for (final m in visible) {
      groups.putIfAbsent(m.league, () => <_MatchItem>[]).add(m);
    }
    final groupNames = groups.keys.toList()
      ..sort((a, b) {
        final ia = leagueOrder.indexOf(a);
        final ib = leagueOrder.indexOf(b);
        if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
        if (ia >= 0) return -1;
        if (ib >= 0) return 1;
        return a.compareTo(b);
      });

    Widget body;
    if (_loading && _matches.isEmpty) {
      body = const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: kGold),
            SizedBox(height: 16),
            Text('بيجيب مباريات اليوم ⚽…',
                style: TextStyle(color: Colors.white70, fontSize: 16)),
          ],
        ),
      );
    } else if (_error != null && _matches.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off, size: 56, color: kGold),
              const SizedBox(height: 14),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(color: Colors.white70, fontSize: 16)),
              const SizedBox(height: 18),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                    backgroundColor: kGold, foregroundColor: Colors.black),
                onPressed: _refreshing ? null : () => _load(manual: true),
                icon: const Icon(Icons.refresh),
                label: const Text('حاول تاني 🔄'),
              ),
            ],
          ),
        ),
      );
    } else {
      body = RefreshIndicator(
        color: kGold,
        onRefresh: () => _load(manual: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
              16, 14, 16, 28 + MediaQuery.of(context).viewPadding.bottom),
          children: [
            Row(
              children: [
                const Icon(Icons.sports_soccer, color: kGold, size: 26),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('مباريات اليوم ⚽ ${_dateText(_today)}',
                          style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 18,
                              color: kGoldLight)),
                      Text(
                        _refreshing
                            ? 'بيحدّث القائمة…'
                            : 'المواعيد بالتوقيت المحلي • ${_matches.length} مباراة'
                                '${_updatedAt == null ? '' : ' • آخر تحديث ${_timeText(_updatedAt!)}'}',
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'تحديث مباريات اليوم',
                  onPressed:
                      _refreshing ? null : () => _load(manual: true),
                  icon: _refreshing
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        )
                      : const Icon(Icons.refresh, color: kGold),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF3A1414),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.redAccent),
                ),
                child: Text(_error!,
                    style: const TextStyle(color: Colors.white)),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in const <List<String>>[
                  <String>['all', 'الكل'],
                  <String>['live', 'مباشر 🔴'],
                  <String>['upcoming', 'القادمة 🕐'],
                  <String>['finished', 'انتهت ✅'],
                ])
                  ChoiceChip(
                    label: Text(entry[1]),
                    selected: _filter == entry[0],
                    selectedColor: kGold,
                    labelStyle: TextStyle(
                      color:
                          _filter == entry[0] ? Colors.black : Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                    side: const BorderSide(color: kLuxBorder),
                    backgroundColor: kLuxSurface,
                    onSelected: (_) => setState(() => _filter = entry[0]),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (visible.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 36),
                child: Text(
                  'مفيش مباريات في الاختيار ده النهاردة ⚽\nجرّب «الكل» أو حدّث القائمة.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 16),
                ),
              )
            else
              for (final name in groupNames) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10, top: 6),
                  child: Row(
                    children: [
                      const Icon(Icons.emoji_events,
                          size: 19, color: kGold),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(name,
                            style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 17,
                                color: kGoldLight)),
                      ),
                      Text('${groups[name]!.length}',
                          style: const TextStyle(color: Colors.white54)),
                    ],
                  ),
                ),
                for (final m in groups[name]!) _matchCard(m),
              ],
            const SizedBox(height: 8),
            const Text(
              'القائمة بتتحدث لوحدها كل يوم، وتقدر تحدّثها يدويًا من زرار التحديث أو بسحب الشاشة لتحت.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white38, fontSize: 12),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: kLuxBg,
      appBar: AppBar(
        backgroundColor: kLuxBg,
        title: const Text('مباريات اليوم ⚽'),
        actions: [
          IconButton(
            tooltip: 'تحديث',
            onPressed: _refreshing ? null : () => _load(manual: true),
            icon: const Icon(Icons.refresh, color: kGold),
          ),
        ],
      ),
      body: _WatermarkBackground(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: body,
          ),
        ),
      ),
    );
  }
}


// ===== شاشة الريموت 📱 =====
// الشاشة دي تستقبل التحكم، أو الموبايل ده يبقى ريموت لشاشة تانية
// عليها Smakovic TV: على نفس الواي فاي برقم PIN، أو عن طريق النت
// من أي مكان بكود اقتران سري طويل.
class RemotePage extends StatefulWidget {
  const RemotePage({super.key});
  @override
  State<RemotePage> createState() => _RemotePageState();
}

class _RemotePageState extends State<RemotePage> {
  final RemoteHub _hub = RemoteHub.instance;
  final TextEditingController _ip = TextEditingController();
  final TextEditingController _pin = TextEditingController();
  final TextEditingController _pair = TextEditingController();
  final TextEditingController _search = TextEditingController();

  // وضع الموبايل كريموت
  String _mode = 'net'; // net | lan
  bool _connected = false;
  bool _busy = false;
  String? _error;
  Map<String, dynamic> _state = <String, dynamic>{};
  List<Map<String, dynamic>> _results = <Map<String, dynamic>>[];
  Timer? _poll;
  Timer? _searchDebounce;
  HttpClient? _netClient;
  StreamSubscription<String>? _netSub;
  int _reqSeq = 0;

  @override
  void initState() {
    super.initState();
    _hub.revision.addListener(_onHub);
    unawaited(_hub.ensurePairCode().then((_) {
      if (mounted) setState(() {});
    }));
    unawaited(SharedPreferences.getInstance().then((p) {
      final ip = p.getString('remote_last_ip') ?? '';
      if (ip.isNotEmpty && mounted) _ip.text = ip;
    }));
  }

  void _onHub() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _hub.revision.removeListener(_onHub);
    _poll?.cancel();
    _searchDebounce?.cancel();
    unawaited(_netSub?.cancel() ?? Future<void>.value());
    _netClient?.close(force: true);
    _ip.dispose();
    _pin.dispose();
    _pair.dispose();
    _search.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  // ---------- عميل الواي فاي المحلي ----------
  String get _lanBase {
    var host = _ip.text.trim();
    host = host.replaceAll('http://', '').replaceAll('https://', '');
    host = host.split('/').first;
    if (!host.contains(':')) host = '$host:${RemoteHub.kLanPort}';
    return 'http://$host';
  }

  Future<Map<String, dynamic>?> _lanGet(String path) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri.parse('$_lanBase$path')
          .replace(queryParameters: <String, String>{
        ...Uri.parse('$_lanBase$path').queryParameters,
        'pin': _pin.text.trim(),
      });
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 6));
      final body = await utf8.decoder.bind(res).join();
      if (res.statusCode != 200) return null;
      return jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>?> _lanCmd(String cmd, Object? arg) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri.parse('$_lanBase/api/cmd').replace(
          queryParameters: <String, String>{'pin': _pin.text.trim()});
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(<String, dynamic>{'cmd': cmd, 'arg': arg}));
      final res = await req.close().timeout(const Duration(seconds: 6));
      final body = await utf8.decoder.bind(res).join();
      if (res.statusCode != 200) return null;
      return jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  // ---------- عميل النت (وسيط مجاني) ----------
  String get _pairNorm => RemoteHub.normalizePairCode(_pair.text);
  String get _cmdTopic => 'smakovic-tv-$_pairNorm-cmd';
  String get _stateTopic => 'smakovic-tv-$_pairNorm-state';

  Future<bool> _netPublishCmd(String cmd, Object? arg) async {
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      final req = await client
          .postUrl(Uri.parse('${RemoteHub.kDefaultRelay}/$_cmdTopic'));
      req.headers.set('Cache', 'no');
      req.headers.set('Priority', 'min');
      req.headers.set('Firebase', 'no');
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(<String, dynamic>{
        'id':
            '${DateTime.now().microsecondsSinceEpoch}-${_reqSeq++}',
        'cmd': cmd,
        'arg': arg,
        'reqId': _reqSeq,
      }));
      final res = await req.close().timeout(const Duration(seconds: 15));
      await res.drain<void>();
      client.close(force: true);
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<void> _netListen() async {
    await _netSub?.cancel();
    _netClient?.close(force: true);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    _netClient = client;
    try {
      final since = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final req = await client.getUrl(Uri.parse(
          '${RemoteHub.kDefaultRelay}/$_stateTopic/json?since=$since'));
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw HttpException('relay');
      _netSub = res
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (line.trim().isEmpty || !mounted) return;
        try {
          final ev = jsonDecode(line) as Map<String, dynamic>;
          if (ev['event'] != 'message') return;
          final m =
              jsonDecode((ev['message'] ?? '').toString())
                  as Map<String, dynamic>;
          if (m['type'] == 'channels') {
            final items = (m['items'] as List? ?? const [])
                .whereType<Map>()
                .map((e) => e.cast<String, dynamic>())
                .toList();
            setState(() => _results = items);
          } else if (m['type'] == 'state') {
            setState(() {
              _state = m;
              _connected = true;
              _error = null;
            });
          }
        } catch (_) {}
      }, onError: (_) {}, onDone: () {
        if (mounted && _connected && _mode == 'net') {
          Future<void>.delayed(const Duration(seconds: 4), () {
            if (mounted && _mode == 'net') unawaited(_netListen());
          });
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'مش عارف أوصل عبر النت دلوقتي. اتأكد إن الشاشة مفعّلة ريموت النت وإن الكود صح.');
      }
    }
  }

  // ---------- اتصال وأوامر موحدة ----------
  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    if (_mode == 'lan') {
      if (_ip.text.trim().isEmpty || _pin.text.trim().length < 4) {
        setState(() {
          _busy = false;
          _error = 'اكتب عنوان الشاشة ورقم PIN اللي ظاهرين عليها.';
        });
        return;
      }
      final s = await _lanGet('/api/state');
      if (!mounted) return;
      if (s == null || s['ok'] != true) {
        setState(() {
          _busy = false;
          _connected = false;
          _error =
              'مش عارف أوصل. اتأكد إن الموبايل والشاشة على نفس الواي فاي، والعنوان والـPIN صح، وريموت الواي فاي مفعّل على الشاشة.';
        });
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('remote_last_ip', _ip.text.trim());
      setState(() {
        _busy = false;
        _connected = true;
        _state = s;
      });
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 3), (_) async {
        final st = await _lanGet('/api/state');
        if (mounted && st != null && st['ok'] == true) {
          setState(() => _state = st);
        }
      });
      unawaited(_doSearch(''));
    } else {
      if (_pairNorm.length < 24) {
        setState(() {
          _busy = false;
          _error = 'كود الاقتران ناقص. انسخه كامل من الشاشة الكبيرة.';
        });
        return;
      }
      await _netListen();
      final ok = await _netPublishCmd('state', null);
      if (!mounted) return;
      setState(() => _busy = false);
      if (!ok) {
        setState(() => _error =
            'مش عارف أوصل للوسيط المجاني دلوقتي. جرّب تاني أو استخدم ريموت الواي فاي.');
        return;
      }
      // الشاشة هترد بحالتها على قناة الحالة؛ لو ما ردتش يبقى
      // الكود غلط أو ريموت النت مش مفعّل عليها.
      Future<void>.delayed(const Duration(seconds: 6), () {
        if (mounted && !_connected && _mode == 'net') {
          setState(() => _error =
              'مفيش رد من الشاشة. اتأكد إن ريموت النت مفعّل عليها وإن كود الاقتران منسوخ صح.');
        }
      });
      unawaited(_doSearch(''));
    }
  }

  void _disconnect() {
    _poll?.cancel();
    unawaited(_netSub?.cancel() ?? Future<void>.value());
    _netClient?.close(force: true);
    setState(() {
      _connected = false;
      _state = <String, dynamic>{};
      _results = <Map<String, dynamic>>[];
    });
  }

  Future<void> _send(String cmd, [Object? arg]) async {
    if (_mode == 'lan') {
      final s = await _lanCmd(cmd, arg);
      if (mounted && s != null && s['ok'] == true) {
        setState(() => _state = s);
      } else if (mounted) {
        _snack('الأمر ما وصلش، اتأكد من الاتصال');
      }
    } else {
      final ok = await _netPublishCmd(cmd, arg);
      if (!ok && mounted) _snack('الأمر ما وصلش، اتأكد من النت');
    }
  }

  Future<void> _doSearch(String q) async {
    if (_mode == 'lan') {
      final r = await _lanGet(
          '/api/channels?q=${Uri.encodeQueryComponent(q)}');
      if (mounted && r != null && r['ok'] == true) {
        setState(() {
          _results = (r['items'] as List? ?? const [])
              .whereType<Map>()
              .map((e) => e.cast<String, dynamic>())
              .toList();
        });
      }
    } else {
      await _netPublishCmd('channels', q);
    }
  }

  // ---------- الواجهة ----------
  Widget _card(String title, List<Widget> children) {
    return Card(
      color: kLuxSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: kLuxBorder),
      ),
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title,
                style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: kGoldLight)),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _bigBtn(IconData icon, String label, VoidCallback? onTap) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 16),
            side: const BorderSide(color: kGold),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: kGoldLight, size: 28),
              const SizedBox(height: 4),
              Text(label, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }

  String _ago(DateTime? t) {
    if (t == null) return 'لسه مفيش اتصال';
    final s = DateTime.now().difference(t).inSeconds;
    if (s < 10) return 'متصل دلوقتي ✅';
    if (s < 60) return 'آخر أمر من $s ثانية';
    return 'آخر أمر من ${s ~/ 60} دقيقة';
  }

  @override
  Widget build(BuildContext context) {
    final playing = _state['playing'] == true;
    final channel = (_state['channel'] ?? '').toString();
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kLuxBg,
        title: const Text('ريموت Smakovic TV 📱'),
      ),
      body: _WatermarkBackground(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
          children: [
            const Text(
              'الريموت ده مخصوص لبرنامج Smakovic TV بس: بيتحكم في القناة والصوت والتشغيل جوه البرنامج، مش في الجهاز ولا أي برنامج تاني.',
              style: TextStyle(color: Colors.white70, height: 1.5),
            ),
            const SizedBox(height: 14),
            // ----- الشاشة دي تستقبل -----
            _card('الشاشة دي تستقبل التحكم 📺', [
              const Text(
                'فعّل على الشاشة الكبيرة أو الويندوز أو التابلت، وبعدين وصّل الموبايل.',
                style: TextStyle(color: Colors.white60, height: 1.5),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('ريموت النت (من أي مكان) 🌍',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(_hub.netOn
                    ? 'شغال • ${_ago(_hub.netLastSeen)}'
                    : 'مقفول'),
                value: _hub.netOn,
                onChanged: (v) async {
                  if (v) {
                    await _hub.startNet();
                  } else {
                    await _hub.stopNet();
                  }
                  if (mounted) setState(() {});
                },
              ),
              if (_hub.pairCode.isNotEmpty) ...[
                const Text('كود الاقتران السري (انسخه في الموبايل):',
                    style: TextStyle(color: Colors.white60)),
                const SizedBox(height: 6),
                SelectableText(
                  RemoteHub.formatPairCode(_hub.pairCode),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      color: kGoldLight,
                      letterSpacing: 1.2),
                ),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(
                              text: RemoteHub.formatPairCode(
                                  _hub.pairCode)));
                          _snack('اتنسخ كود الاقتران ✅');
                        },
                        icon: const Icon(Icons.copy),
                        label: const Text('انسخ الكود'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await _hub.newPairCode();
                          if (mounted) setState(() {});
                          _snack(
                              'اتعمل كود جديد، الكود القديم ما بقاش شغال');
                        },
                        icon: const Icon(Icons.refresh),
                        label: const Text('كود جديد'),
                      ),
                    ),
                  ],
                ),
                const Text(
                  '⚠️ الكود ده سرّي زي كلمة السر: اللي معاه الكود يقدر يتحكم في البرنامج من أي مكان. ما تبعتوش لحد غريب، ولو شكيت إنه اتعرف اعمل كود جديد.',
                  style: TextStyle(color: Colors.orangeAccent, height: 1.5),
                ),
              ],
              const Divider(height: 28),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('ريموت الواي فاي (نفس الشبكة) 📶',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(_hub.lanOn
                    ? 'شغال • ${_ago(_hub.lanLastSeen)}'
                    : 'مقفول'),
                value: _hub.lanOn,
                onChanged: (v) async {
                  if (v) {
                    final err = await _hub.startLan();
                    if (err != null) _snack(err);
                  } else {
                    await _hub.stopLan();
                  }
                  if (mounted) setState(() {});
                },
              ),
              if (_hub.lanOn) ...[
                if (_hub.lanAddresses.isEmpty)
                  const Text(
                    'مش لاقي عنوان شبكة للجهاز ده. اتأكد إنه متصل بالواي فاي.',
                    style: TextStyle(color: Colors.orangeAccent),
                  )
                else
                  for (final a in _hub.lanAddresses)
                    SelectableText(
                      'العنوان: $a:${_hub.lanPort}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                const SizedBox(height: 6),
                SelectableText(
                  'رقم PIN: ${_hub.lanPin}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      color: kGoldLight,
                      letterSpacing: 3),
                ),
                const Text(
                  'من الموبايل: افتح Smakovic TV ← الريموت ← «الموبايل ده ريموت» ← واي فاي، واكتب العنوان والـPIN. أو افتح العنوان في متصفح الموبايل على نفس الواي فاي. على ويندوز لو سألك الجدار الناري، اسمح للبرنامج على الشبكة الخاصة.',
                  style: TextStyle(color: Colors.white60, height: 1.5),
                ),
              ],
            ]),
            // ----- الموبايل ده ريموت -----
            _card('الموبايل ده ريموت 📱', [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment<String>(
                      value: 'net',
                      icon: Icon(Icons.public),
                      label: Text('عن طريق النت')),
                  ButtonSegment<String>(
                      value: 'lan',
                      icon: Icon(Icons.wifi),
                      label: Text('نفس الواي فاي')),
                ],
                selected: <String>{_mode},
                onSelectionChanged: _connected
                    ? null
                    : (s) => setState(() {
                          _mode = s.first;
                          _error = null;
                        }),
              ),
              const SizedBox(height: 12),
              if (_mode == 'net')
                TextField(
                  controller: _pair,
                  enabled: !_connected,
                  decoration: const InputDecoration(
                    labelText: 'كود الاقتران من الشاشة الكبيرة',
                    hintText: 'XXXX-XXXX-XXXX-…',
                    border: OutlineInputBorder(),
                  ),
                )
              else ...[
                TextField(
                  controller: _ip,
                  enabled: !_connected,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'عنوان الشاشة (مثال 192.168.1.20)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _pin,
                  enabled: !_connected,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'رقم PIN',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (!_connected)
                FilledButton.icon(
                  onPressed: _busy ? null : _connect,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.link),
                  label: const Text('وصّل'),
                )
              else
                OutlinedButton.icon(
                  onPressed: _disconnect,
                  icon: const Icon(Icons.link_off),
                  label: const Text('افصل'),
                ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!,
                    style: const TextStyle(
                        color: Colors.orangeAccent, height: 1.5)),
              ],
              if (_connected) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: kLuxBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: kLuxBorder),
                  ),
                  child: Text(
                    channel.isEmpty
                        ? 'متصل ✅ — اختار قناة من تحت'
                        : '📺 $channel${playing ? '' : ' ⏸️'}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: kGoldLight),
                  ),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  _bigBtn(Icons.skip_previous, 'قناة -',
                      () => _send('prev')),
                  _bigBtn(
                      playing ? Icons.pause : Icons.play_arrow,
                      playing ? 'إيقاف' : 'تشغيل',
                      () => _send('toggle')),
                  _bigBtn(
                      Icons.skip_next, 'قناة +', () => _send('next')),
                ]),
                Row(children: [
                  _bigBtn(Icons.volume_down, 'صوت -',
                      () => _send('volDown')),
                  _bigBtn(
                      _state['muted'] == true
                          ? Icons.volume_off
                          : Icons.volume_mute,
                      'كتم',
                      () => _send('mute')),
                  _bigBtn(Icons.volume_up, 'صوت +',
                      () => _send('volUp')),
                  _bigBtn(Icons.fullscreen, 'ملء الشاشة',
                      () => _send('fullscreen')),
                ]),
                const SizedBox(height: 10),
                TextField(
                  controller: _search,
                  onChanged: (v) {
                    _searchDebounce?.cancel();
                    _searchDebounce =
                        Timer(const Duration(milliseconds: 350),
                            () => _doSearch(v.trim()));
                  },
                  decoration: const InputDecoration(
                    labelText: 'دوّر على قناة واختارها من الموبايل 🔍',
                    prefixIcon: Icon(Icons.search, color: kGold),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                if (_results.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'مفيش نتائج لسه. لو الشاشة على القائمة الرئيسية هتظهر قنواتها، ولو قناة شغالة هتظهر قنوات قائمتها.',
                      style: TextStyle(color: Colors.white54),
                    ),
                  )
                else
                  for (final it in _results.take(60))
                    ListTile(
                      dense: true,
                      leading: Icon(
                          it['current'] == true
                              ? Icons.play_arrow
                              : Icons.live_tv,
                          color: kGold),
                      title: Text((it['name'] ?? '').toString(),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: (it['group'] ?? '').toString().isEmpty
                          ? null
                          : Text((it['group'] ?? '').toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                      onTap: () => _send('select', it['id']),
                    ),
              ],
            ]),
            const Text(
              'حدود ريموت النت بصراحة: الأوامر بتمر عبر وسيط مجاني عام (ntfy.sh) من غير حساب ولا تكلفة، فلو الوسيط وقع أو النت قطع الريموت بيقف لحد ما يرجع، وريموت الواي فاي يفضل شغال في البيت. اللي بيمر عبر الوسيط هو الأوامر وأسماء القنوات بس، مش روابط البث ولا بيانات اشتراكك. الاقتران مرة واحدة بالكود، وبعدها الكود بيتحفظ على الشاشة.',
              style: TextStyle(color: Colors.white54, height: 1.6),
            ),
          ],
        ),
      ),
    );
  }
}

