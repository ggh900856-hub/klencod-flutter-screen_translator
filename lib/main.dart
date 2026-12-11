import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:video_thumbnail/video_thumbnail.dart';

void main() => runApp(const TranslatorApp());

class TranslatorApp extends StatelessWidget {
  const TranslatorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'مترجم الفيديو',
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1B5E8C),
      ),
      home: const HomeScreen(),
    );
  }
}

// ---------------------------------------------------------------------------
// نماذج البيانات
// ---------------------------------------------------------------------------
class TextItem {
  final String text;
  final Rect rect; // إحداثيات نسبية من 0 إلى 1
  String translated;
  TextItem(this.text, this.rect, [this.translated = '']);
}

class FrameResult {
  final int timeMs;
  final List<TextItem> items;
  FrameResult(this.timeMs, this.items);
}

class SubEntry {
  final int start;
  final int end;
  final String text;
  SubEntry(this.start, this.end, this.text);
}

const Map<String, String> kTargets = {
  'ar': 'العربية',
  'en': 'الإنجليزية',
  'fr': 'الفرنسية',
  'es': 'الإسبانية',
  'tr': 'التركية',
  'de': 'الألمانية',
};

const List<String> kScriptNames = [
  'لاتيني (إنجليزي، فرنسي، إسباني...)',
  'صيني',
  'ياباني',
  'كوري',
];

TextRecognitionScript scriptByIndex(int i) {
  switch (i) {
    case 1:
      return TextRecognitionScript.chinese;
    case 2:
      return TextRecognitionScript.japanese;
    case 3:
      return TextRecognitionScript.korean;
    default:
      return TextRecognitionScript.latin;
  }
}

// ---------------------------------------------------------------------------
// الشاشة الرئيسية
// ---------------------------------------------------------------------------
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Scaffold(
      appBar: AppBar(title: const Text('مترجم الفيديو')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const SizedBox(height: 20),
            Card(
              elevation: 3,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const VideoTranslateScreen()),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Icon(Icons.video_library, size: 48, color: primary),
                      const SizedBox(width: 16),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('ترجمة فيديو من التليفون',
                                style: TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.bold)),
                            SizedBox(height: 4),
                            Text('اختار فيديو وهنترجم النصوص المكتوبة فيه',
                                style: TextStyle(color: Colors.black54)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              color: Colors.black12,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    const Icon(Icons.layers, size: 48, color: Colors.black38),
                    const SizedBox(width: 16),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('ترجمة فوق التطبيقات (تويتر وغيره)',
                              style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.black54)),
                          SizedBox(height: 4),
                          Text('المرحلة الجاية',
                              style: TextStyle(color: Colors.black45)),
                        ],
                      ),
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

// ---------------------------------------------------------------------------
// شاشة ترجمة الفيديو
// ---------------------------------------------------------------------------
class VideoTranslateScreen extends StatefulWidget {
  const VideoTranslateScreen({super.key});

  @override
  State<VideoTranslateScreen> createState() => _VideoTranslateScreenState();
}

class _VideoTranslateScreenState extends State<VideoTranslateScreen> {
  VideoPlayerController? _vc;
  String? _videoPath;

  // الإعدادات
  int _scriptIndex = 0;
  String _target = 'ar';
  double _interval = 1.0; // ثواني بين كل لقطة

  // حالة التحليل
  bool _analyzing = false;
  bool _cancel = false;
  double _progress = 0;
  int _stepUsed = 1000;
  List<FrameResult> _frames = [];
  final Map<String, String> _cache = {};

  // العرض
  bool _overlayOnVideo = true;

  @override
  void dispose() {
    _cancel = true;
    _vc?.removeListener(_onTick);
    _vc?.dispose();
    super.dispose();
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------------ اختيار
  Future<void> _pickVideo() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final x = await ImagePicker().pickVideo(source: ImageSource.gallery);
      if (x == null) return;

      _vc?.removeListener(_onTick);
      await _vc?.dispose();

      final c = VideoPlayerController.file(File(x.path));
      await c.initialize();
      c.addListener(_onTick);

      if (!mounted) return;
      setState(() {
        _vc = c;
        _videoPath = x.path;
        _frames = [];
        _progress = 0;
      });
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('تعذر فتح الفيديو: $e')));
    }
  }

  // ------------------------------------------------------------------ ترجمة
  Future<String> _translate(String text) async {
    final key = '$_target|$text';
    final cached = _cache[key];
    if (cached != null) return cached;

    try {
      final uri = Uri.https('translate.googleapis.com', '/translate_a/single', {
        'client': 'gtx',
        'sl': 'auto',
        'tl': _target,
        'dt': 't',
        'q': text,
      });
      final r = await http.get(uri).timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        final data = jsonDecode(r.body);
        final parts = data[0] as List?;
        if (parts != null) {
          final sb = StringBuffer();
          for (final seg in parts) {
            if (seg is List && seg.isNotEmpty && seg[0] != null) {
              sb.write(seg[0]);
            }
          }
          final out = sb.toString().trim();
          if (out.isNotEmpty) {
            _cache[key] = out;
            return out;
          }
        }
      }
    } catch (_) {}
    return '';
  }

  bool _isUseful(String t) {
    final s = t.trim();
    if (s.length < 2) return false;
    return RegExp(r'\p{L}', unicode: true).hasMatch(s);
  }

  Future<Size> _imageSize(String path) async {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final f = await codec.getNextFrame();
    final s = Size(f.image.width.toDouble(), f.image.height.toDouble());
    f.image.dispose();
    codec.dispose();
    return s;
  }

  // ------------------------------------------------------------------ تحليل
  Future<void> _analyze() async {
    final path = _videoPath;
    final vc = _vc;
    if (path == null || vc == null) return;

    final messenger = ScaffoldMessenger.of(context);
    final durationMs = vc.value.duration.inMilliseconds;
    if (durationMs <= 0) {
      messenger.showSnackBar(const SnackBar(content: Text('الفيديو فاضي')));
      return;
    }

    await vc.pause();

    final step = (_interval * 1000).round();
    final recognizer = TextRecognizer(script: scriptByIndex(_scriptIndex));

    setState(() {
      _analyzing = true;
      _cancel = false;
      _progress = 0;
      _frames = [];
      _stepUsed = step;
    });

    int failedTranslations = 0;

    try {
      for (int t = 0; t < durationMs; t += step) {
        if (_cancel || !mounted) break;

        String? file;
        try {
          file = await VideoThumbnail.thumbnailFile(
            video: path,
            imageFormat: ImageFormat.JPEG,
            maxWidth: 1280,
            quality: 85,
            timeMs: t,
          );
        } catch (_) {
          file = null;
        }

        if (file != null) {
          try {
            final size = await _imageSize(file);
            final result =
                await recognizer.processImage(InputImage.fromFilePath(file));

            final items = <TextItem>[];
            for (final b in result.blocks) {
              final text = b.text.replaceAll('\n', ' ').trim();
              if (!_isUseful(text)) continue;
              final r = b.boundingBox;
              final rect = Rect.fromLTWH(
                (r.left / size.width).clamp(0.0, 1.0),
                (r.top / size.height).clamp(0.0, 1.0),
                (r.width / size.width).clamp(0.0, 1.0),
                (r.height / size.height).clamp(0.0, 1.0),
              );
              items.add(TextItem(text, rect));
            }

            for (final it in items) {
              if (_cancel) break;
              it.translated = await _translate(it.text);
              if (it.translated.isEmpty) failedTranslations++;
            }

            _frames.add(FrameResult(t, items));
          } catch (_) {
            // لقطة فشلت، نكمل على اللي بعدها
          }

          try {
            await File(file).delete();
          } catch (_) {}
        }

        if (mounted) {
          setState(() => _progress = (t / durationMs).clamp(0.0, 1.0));
        }
      }
    } finally {
      await recognizer.close();
    }

    if (!mounted) return;
    setState(() {
      _analyzing = false;
      _progress = 1;
    });

    if (_cancel) {
      messenger.showSnackBar(const SnackBar(content: Text('تم إيقاف الترجمة')));
    } else if (failedTranslations > 0) {
      messenger.showSnackBar(SnackBar(
          content: Text(
              'تعذرت ترجمة $failedTranslations نص. تأكد من اتصال الإنترنت وجرّب تاني.')));
    } else if (_entries().isEmpty) {
      messenger.showSnackBar(const SnackBar(
          content: Text('ملقيتش نصوص مكتوبة في الفيديو. جرّب تغيّر لغة النص.')));
    } else {
      messenger.showSnackBar(const SnackBar(content: Text('خلصت الترجمة ✅')));
    }
  }

  // ------------------------------------------------------------------ عرض
  FrameResult? _currentFrame() {
    final vc = _vc;
    if (vc == null || _frames.isEmpty) return null;
    final pos = vc.value.position.inMilliseconds;
    FrameResult? best;
    for (final f in _frames) {
      if (f.timeMs <= pos) {
        best = f;
      } else {
        break;
      }
    }
    if (best == null) return null;
    if (pos - best.timeMs > _stepUsed * 1.5) return null;
    return best;
  }

  String _frameText(FrameResult f) => f.items
      .map((e) => e.translated)
      .where((t) => t.isNotEmpty)
      .join('\n');

  List<SubEntry> _entries() {
    final out = <SubEntry>[];
    int i = 0;
    while (i < _frames.length) {
      final f = _frames[i];
      final text = _frameText(f);
      if (text.isEmpty) {
        i++;
        continue;
      }
      int end = f.timeMs + _stepUsed;
      int j = i + 1;
      while (j < _frames.length && _frameText(_frames[j]) == text) {
        end = _frames[j].timeMs + _stepUsed;
        j++;
      }
      out.add(SubEntry(f.timeMs, end, text));
      i = j;
    }
    return out;
  }

  String _ts(int ms) {
    final h = (ms ~/ 3600000).toString().padLeft(2, '0');
    final m = ((ms % 3600000) ~/ 60000).toString().padLeft(2, '0');
    final s = ((ms % 60000) ~/ 1000).toString().padLeft(2, '0');
    final r = (ms % 1000).toString().padLeft(3, '0');
    return '$h:$m:$s,$r';
  }

  String _mmss(int ms) {
    final m = (ms ~/ 60000).toString().padLeft(2, '0');
    final s = ((ms % 60000) ~/ 1000).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _copySrt() async {
    final entries = _entries();
    final sb = StringBuffer();
    for (int i = 0; i < entries.length; i++) {
      final e = entries[i];
      sb.writeln(i + 1);
      sb.writeln('${_ts(e.start)} --> ${_ts(e.end)}');
      sb.writeln(e.text);
      sb.writeln();
    }
    await Clipboard.setData(ClipboardData(text: sb.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم نسخ الترجمة بصيغة SRT')));
  }

  Widget _videoArea() {
    final vc = _vc!;
    final frame = _overlayOnVideo ? _currentFrame() : null;
    final dir = _target == 'ar' ? TextDirection.rtl : TextDirection.ltr;

    return AspectRatio(
      aspectRatio: vc.value.aspectRatio == 0 ? 16 / 9 : vc.value.aspectRatio,
      child: Stack(
        children: [
          Positioned.fill(child: VideoPlayer(vc)),
          if (frame != null)
            Positioned.fill(
              child: LayoutBuilder(builder: (context, c) {
                final w = c.maxWidth;
                final h = c.maxHeight;
                final boxes = <Widget>[];
                for (final it in frame.items) {
                  if (it.translated.isEmpty) continue;
                  final bw = (it.rect.width * w).clamp(90.0, w).toDouble();
                  final left = (it.rect.left * w).clamp(0.0, w - bw).toDouble();
                  final top = (it.rect.top * h).clamp(0.0, h).toDouble();
                  final fs = (it.rect.height * h * 0.5).clamp(10.0, 18.0);
                  boxes.add(Positioned(
                    left: left,
                    top: top,
                    width: bw,
                    child: Container(
                      constraints:
                          BoxConstraints(minHeight: it.rect.height * h),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 2),
                      alignment: Alignment.center,
                      color: Colors.black.withValues(alpha: 0.82),
                      child: Text(
                        it.translated,
                        textDirection: dir,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: fs.toDouble(),
                            fontWeight: FontWeight.w600,
                            height: 1.25),
                      ),
                    ),
                  ));
                }
                return Stack(clipBehavior: Clip.hardEdge, children: boxes);
              }),
            ),
        ],
      ),
    );
  }

  Widget _bottomSubtitle() {
    final frame = _currentFrame();
    final text = frame == null ? '' : _frameText(frame);
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      child: Text(
        text.isEmpty ? '—' : text,
        textDirection: _target == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white, fontSize: 17, height: 1.4),
      ),
    );
  }

  Widget _intervalChip(String label, double v) {
    return ChoiceChip(
      label: Text(label),
      selected: _interval == v,
      onSelected: _analyzing ? null : (_) => setState(() => _interval = v),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vc = _vc;
    final entries = _entries();

    return Scaffold(
      appBar: AppBar(title: const Text('ترجمة فيديو من التليفون')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (vc == null)
              Container(
                height: 200,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.black12,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text('اختار فيديو من التليفون',
                    style: TextStyle(fontSize: 16)),
              )
            else ...[
              _videoArea(),
              VideoProgressIndicator(vc, allowScrubbing: true),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton.filledTonal(
                    iconSize: 30,
                    onPressed: () {
                      vc.value.isPlaying ? vc.pause() : vc.play();
                    },
                    icon: Icon(
                        vc.value.isPlaying ? Icons.pause : Icons.play_arrow),
                  ),
                ],
              ),
              if (!_overlayOnVideo && _frames.isNotEmpty) _bottomSubtitle(),
            ],
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _analyzing ? null : _pickVideo,
              icon: const Icon(Icons.video_library),
              label: Text(vc == null ? 'اختيار فيديو' : 'تغيير الفيديو'),
            ),
            if (vc != null) ...[
              const SizedBox(height: 16),
              const Text('لغة النص المكتوب في الفيديو',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              DropdownMenu<int>(
                expandedInsets: EdgeInsets.zero,
                initialSelection: _scriptIndex,
                enabled: !_analyzing,
                dropdownMenuEntries: [
                  for (int i = 0; i < kScriptNames.length; i++)
                    DropdownMenuEntry(value: i, label: kScriptNames[i]),
                ],
                onSelected: (v) => setState(() => _scriptIndex = v ?? 0),
              ),
              const SizedBox(height: 14),
              const Text('الترجمة إلى',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              DropdownMenu<String>(
                expandedInsets: EdgeInsets.zero,
                initialSelection: _target,
                enabled: !_analyzing,
                dropdownMenuEntries: [
                  for (final e in kTargets.entries)
                    DropdownMenuEntry(value: e.key, label: e.value),
                ],
                onSelected: (v) => setState(() => _target = v ?? 'ar'),
              ),
              const SizedBox(height: 14),
              const Text('الفاصل بين اللقطات (أقل = أدق وأبطأ)',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 10,
                children: [
                  _intervalChip('نص ثانية', 0.5),
                  _intervalChip('ثانية', 1),
                  _intervalChip('ثانيتين', 2),
                  _intervalChip('3 ثواني', 3),
                ],
              ),
              const SizedBox(height: 18),
              if (_analyzing) ...[
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: 8),
                Text('جاري القراءة والترجمة... ${(_progress * 100).round()}%',
                    textAlign: TextAlign.center),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => setState(() => _cancel = true),
                  icon: const Icon(Icons.stop),
                  label: const Text('إيقاف'),
                ),
              ] else
                FilledButton.icon(
                  onPressed: _analyze,
                  icon: const Icon(Icons.translate),
                  label: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('ابدأ الترجمة', style: TextStyle(fontSize: 16)),
                  ),
                ),
            ],
            if (_frames.isNotEmpty) ...[
              const SizedBox(height: 20),
              const Text('طريقة العرض',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 10,
                children: [
                  ChoiceChip(
                    label: const Text('فوق مكان النص الأصلي'),
                    selected: _overlayOnVideo,
                    onSelected: (_) => setState(() => _overlayOnVideo = true),
                  ),
                  ChoiceChip(
                    label: const Text('تحت الفيديو'),
                    selected: !_overlayOnVideo,
                    onSelected: (_) => setState(() => _overlayOnVideo = false),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Expanded(
                    child: Text('كل الترجمة',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.bold)),
                  ),
                  TextButton.icon(
                    onPressed: entries.isEmpty ? null : _copySrt,
                    icon: const Icon(Icons.copy),
                    label: const Text('نسخ SRT'),
                  ),
                ],
              ),
              if (entries.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('لا يوجد نص مترجم.'),
                ),
              for (final e in entries)
                Card(
                  child: ListTile(
                    onTap: () =>
                        _vc?.seekTo(Duration(milliseconds: e.start)),
                    leading: Text(_mmss(e.start),
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    title: Text(
                      e.text,
                      textDirection: _target == 'ar'
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}