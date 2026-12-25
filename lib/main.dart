import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:video_player/video_player.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:camera/camera.dart';
import 'package:file_selector/file_selector.dart';
import 'package:photo_manager/photo_manager.dart';

// ═══════════════════════════════════════════════════════════════
// Если видишь [permission-denied] — открой Firebase Console →
// Realtime Database → Rules и вставь правила из конца файла
// (или из сообщения ассистента).
// ═══════════════════════════════════════════════════════════════

class SLineColors {
  // dark — Telegram dark
  static const dBg = Color(0xFF0E1621);
  static const dPanel = Color(0xFF17212B);
  static const dHover = Color(0xFF202B36);
  static const dText = Color(0xFFF5F7FA);
  static const dMuted = Color(0xFF8B9AA8);
  static const dInput = Color(0xFF242F3D);
  static const dBubble = Color(0xFF182533);
  // light — Telegram
  static const lBg = Color(0xFFF2F2F7);
  static const lPanel = Color(0xFFFFFFFF);
  static const lHover = Color(0xFFE5E5EA);
  static const lText = Color(0xFF000000);
  static const lMuted = Color(0xFF8E8E93);
  static const lInput = Color(0xFFEFEFF4);
  static const lBubble = Color(0xFFFFFFFF);

  static const accentA = Color(0xFF3390EC);
  static const accentB = Color(0xFF2AABEE);
  static const mint = Color(0xFF34C759);
  static const danger = Color(0xFFFF3B30);
}

/// Стекло на всех платформах (Telegram-like)
bool get slineGlass => true;

/// Заголовки для CDN (catbox/B2 часто режут клиент без UA)
const Map<String, String> kMediaHeaders = {
  'User-Agent':
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/121.0.0.0 Mobile Safari/537.36',
  'Accept': '*/*',
  'Accept-Language': 'en-US,en;q=0.9,ru;q=0.8',
  'Referer': 'https://catbox.moe/',
};

Future<File> downloadMediaToTemp(String url, {String? extHint}) async {
  // tmpfiles.org: https://tmpfiles.org/123/name → https://tmpfiles.org/dl/123/name
  var fixed = url.trim();
  // Private B2 (с веба) — нужен signed URL
  try {
    if (B2Storage.isB2Url(fixed)) {
      fixed = await B2Storage.resolveDownloadUrl(fixed);
    }
  } catch (_) {}
  if (fixed.contains('tmpfiles.org/') && !fixed.contains('tmpfiles.org/dl/')) {
    fixed = fixed.replaceFirst('tmpfiles.org/', 'tmpfiles.org/dl/');
  }
  // litterbox иногда отдаёт litter.catbox.moe / litterbox.catbox.moe
  final candidates = <String>{fixed};
  if (fixed.contains('litter.catbox.moe')) {
    candidates.add(fixed.replaceFirst('litter.catbox.moe', 'litterbox.catbox.moe'));
  }
  if (fixed.contains('litterbox.catbox.moe')) {
    candidates.add(fixed.replaceFirst('litterbox.catbox.moe', 'litter.catbox.moe'));
  }
  // files.catbox.moe ↔ catbox.moe
  if (fixed.contains('files.catbox.moe')) {
    candidates.add(fixed.replaceFirst('files.catbox.moe', 'catbox.moe'));
  }

  Object? lastErr;
  http.Response? res;

  // Несколько попыток: catbox/CDN часто рвут соединение (errno 104)
  final attempts = <Map<String, String>>[
    {
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/121.0.0.0 Safari/537.36',
      'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
    },
    Map<String, String>.from(kMediaHeaders),
    {
      'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36',
      'Accept': '*/*',
      'Referer': 'https://litterbox.catbox.moe/',
    },
    {
      'User-Agent': 'Mozilla/5.0',
      'Accept': '*/*',
      'Referer': 'https://catbox.moe/',
    },
    {}, // без заголовков
  ];

  outer:
  for (final cand in candidates) {
    final uri = Uri.parse(cand);
    for (var i = 0; i < attempts.length; i++) {
      try {
        res = await http
            .get(uri, headers: attempts[i].isEmpty ? null : attempts[i])
            .timeout(const Duration(seconds: 25));
        if (res.statusCode >= 200 &&
            res.statusCode < 300 &&
            res.bodyBytes.isNotEmpty) {
          break outer;
        }
        lastErr = 'HTTP ${res.statusCode}';
        res = null;
      } catch (e) {
        lastErr = e;
        res = null;
        await Future<void>.delayed(Duration(milliseconds: 150 * (i + 1)));
      }
    }
  }

  if (res == null ||
      res.statusCode < 200 ||
      res.statusCode >= 300 ||
      res.bodyBytes.isEmpty) {
    throw Exception('Скачивание: $lastErr');
  }

  var ext = extHint ?? 'bin';
  final path = url.toLowerCase();
  if (path.contains('.jpg') || path.contains('.jpeg')) {
    ext = 'jpg';
  } else if (path.contains('.png')) {
    ext = 'png';
  } else if (path.contains('.webp')) {
    ext = 'webp';
  } else if (path.contains('.gif')) {
    ext = 'gif';
  } else if (path.contains('.mp4')) {
    ext = 'mp4';
  } else if (path.contains('.webm')) {
    ext = 'webm';
  } else if (path.contains('.m4a')) {
    ext = 'm4a';
  } else if (path.contains('.mp3')) {
    ext = 'mp3';
  } else if (path.contains('.ogg')) {
    ext = 'ogg';
  } else {
    final ct = (res.headers['content-type'] ?? '').toLowerCase();
    if (ct.contains('jpeg')) {
      ext = 'jpg';
    } else if (ct.contains('png')) {
      ext = 'png';
    } else if (ct.contains('gif')) {
      ext = 'gif';
    } else if (ct.contains('mp4')) {
      ext = 'mp4';
    } else if (ct.contains('webm')) {
      ext = 'webm';
    } else if (ct.contains('audio')) {
      ext = 'm4a';
    }
  }
  final dir = await getTemporaryDirectory();
  final f =
      File('${dir.path}/sl_${DateTime.now().millisecondsSinceEpoch}.$ext');
  await f.writeAsBytes(res.bodyBytes, flush: true);
  return f;
}

/// Картинка с headers (catbox и др.)
class SLineNetImage extends StatelessWidget {
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;
  const SLineNetImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.errorBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final u = normalizeMediaUrl(url);
    // SVG data URI — Flutter Image.memory не рендерит SVG
    if (u.startsWith('data:image/svg') ||
        u.contains('data:image/svg+xml')) {
      return SizedBox(
        width: width ?? 120,
        height: height ?? 120,
        child: errorBuilder?.call(context, 'svg', null) ??
            const Icon(Icons.image_not_supported_outlined),
      );
    }
    if (u.startsWith('data:image')) {
      try {
        final comma = u.indexOf(',');
        if (comma < 0) throw Exception('bad data uri');
        final payload = u.substring(comma + 1);
        final meta = u.substring(0, comma).toLowerCase();
        final bytes = meta.contains(';base64')
            ? base64Decode(payload)
            : Uint8List.fromList(payload.codeUnits);
        return Image.memory(bytes,
            width: width, height: height, fit: fit,
            errorBuilder: errorBuilder);
      } catch (e) {
        return errorBuilder?.call(context, e, null) ??
            const Icon(Icons.broken_image);
      }
    }
    final headers = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/121.0.0.0 Safari/537.36',
      'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
    };
    final low = u.toLowerCase();
    if (low.contains('catbox')) {
      headers['Referer'] = 'https://catbox.moe/';
    } else if (low.contains('giphy.com') || low.contains('tenor.com')) {
      headers['Referer'] = 'https://giphy.com/';
    }
    return Image.network(
      u,
      width: width,
      height: height,
      fit: fit,
      headers: headers,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: errorBuilder ??
          (_, __, ___) => const Icon(Icons.broken_image),
      loadingBuilder: (c, child, p) {
        if (p == null) return child;
        return SizedBox(
          width: width ?? 120,
          height: height ?? 120,
          child: const Center(
              child: CircularProgressIndicator(strokeWidth: 2)),
        );
      },
    );
  }
}

/// Скачивает медиа на диск (tmpfiles/catbox/B2), потом показывает — надёжнее Image.network
class _DlImage extends StatefulWidget {
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;
  const _DlImage({
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.errorBuilder,
  });
  @override
  State<_DlImage> createState() => _DlImageState();
}

class _DlImageState extends State<_DlImage> {
  File? _file;
  Object? _err;
  bool _loading = true;
  String? _resolvedUrl;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _DlImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = null;
      _file = null;
    });
    final u = normalizeMediaUrl(widget.url);
    if (u.startsWith('data:image/svg') ||
        u.contains('data:image/svg+xml')) {
      if (mounted) {
        setState(() {
          _loading = false;
          _err = 'svg';
        });
      }
      return;
    }
    if (u.startsWith('data:image')) {
      try {
        final comma = u.indexOf(',');
        if (comma < 0) throw Exception('bad data uri');
        final bytes = base64Decode(u.substring(comma + 1));
        final dir = await getTemporaryDirectory();
        final f = File(
            '${dir.path}/img_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await f.writeAsBytes(bytes, flush: true);
        if (mounted) {
          setState(() {
            _file = f;
            _loading = false;
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _err = e;
            _loading = false;
          });
        }
      }
      return;
    }
    if (!u.startsWith('http')) {
      final f = File(u);
      if (await f.exists()) {
        if (mounted) {
          setState(() {
            _file = f;
            _loading = false;
          });
        }
        return;
      }
    }
    try {
      var fetchUrl = u;
      if (B2Storage.isB2Url(u)) {
        fetchUrl = await B2Storage.resolveDownloadUrl(u);
      }
      if (mounted) setState(() => _resolvedUrl = fetchUrl);
      final f = await downloadMediaToTemp(fetchUrl, extHint: 'jpg');
      if (mounted) {
        setState(() {
          _file = f;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _err = e;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return SizedBox(
        width: widget.width ?? 120,
        height: widget.height ?? 120,
        child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_err != null || _file == null) {
      // Fallback: прямая загрузка через Image.network (B2 — signed URL)
      final u = (_resolvedUrl ?? widget.url).trim();
      if (u.startsWith('http')) {
        return Image.network(
          u,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/121.0.0.0 Safari/537.36',
            'Accept': 'image/*,*/*;q=0.8',
            'Referer': u.contains('litter')
                ? 'https://litterbox.catbox.moe/'
                : 'https://catbox.moe/',
          },
          errorBuilder: widget.errorBuilder ??
              (_, __, ___) => const Icon(Icons.broken_image),
          loadingBuilder: (c, child, p) {
            if (p == null) return child;
            return SizedBox(
              width: widget.width ?? 120,
              height: widget.height ?? 120,
              child: const Center(
                  child: CircularProgressIndicator(strokeWidth: 2)),
            );
          },
        );
      }
      return widget.errorBuilder?.call(context, _err ?? 'err', null) ??
          const Icon(Icons.broken_image);
    }
    return Image.file(
      _file!,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      errorBuilder: widget.errorBuilder ??
          (_, __, ___) => const Icon(Icons.broken_image),
    );
  }
}

class SLineGlass extends StatelessWidget {
  final Widget child;
  final double blur;
  final BorderRadius? radius;
  final Color? tint;
  final Border? border;
  /// true = liquid_glass_easy (рефракция / frost как TG iOS)
  final bool liquid;
  const SLineGlass({
    super.key,
    required this.child,
    this.blur = 22,
    this.radius,
    this.tint,
    this.border,
    this.liquid = true,
  });

  @override
  Widget build(BuildContext context) {
    final r = radius ?? BorderRadius.circular(16);
    final isLight = themeCtrl.light;
    final base = tint ??
        (isLight
            ? Colors.white.withValues(alpha: 0.18)
            : const Color(0xFF1C1C1E).withValues(alpha: 0.22));
    final corner = r.topLeft.x > 0 ? r.topLeft.x : 16.0;
    final rim = isLight
        ? Colors.white.withValues(alpha: 0.55)
        : Colors.white.withValues(alpha: 0.16);

    if (liquid) {
      return ClipRRect(
        borderRadius: r,
        child: LiquidGlassLens(
          style: LiquidGlassStyle(
            shape: LiquidGlassShape.continuousRoundedRectangle(
              cornerRadius: corner,
            ),
            appearance: LiquidGlassAppearance(
              color: base,
              saturation: isLight ? 1.1 : 1.15,
              blur: LiquidGlassBlur(sigmaX: 2.2, sigmaY: 2.2),
            ),
            refraction: LiquidGlassRefraction(
              refractionType: OpticalRefraction(
                refraction: 1.5,
                refractionWidth: 24,
                depth: 0.7,
              ),
            ),
          ),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: r,
              border: border ?? Border.all(color: rim, width: 0.65),
            ),
            child: child,
          ),
        ),
      );
    }

    // fallback без пакета
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          decoration: BoxDecoration(
            color: base,
            borderRadius: r,
            border: border ?? Border.all(color: rim, width: 0.6),
          ),
          child: child,
        ),
      ),
    );
  }
}


/// Нижняя панель 1в1 Telegram iOS:
/// - настоящее размытие (BackdropFilter)
/// - капсула едет за пальцем (drag)
/// - при ведении капсула уже и выше
/// - spring + haptic
/// Единый порог планшетного двухпанельного режима (список чатов + чат).
/// Используется и в _MainShellState (нижняя панель), и в _ChatsPageState.
bool slineIsTabletSplit(Size s) => s.shortestSide >= 600 && s.width >= 800;

/// Ширина левой колонки списка чатов на планшете.
double slineTabletListWidth(Size s) =>
    (s.width * 0.36).clamp(320.0, 420.0).toDouble();

/// Информация о группе/канале из RTDB (поддерживает мобильные и веб-форматы
/// ключей: c_<id>, g_<id>, веб g_<ms>_<uid6> в groups/channels/tables/*).
class SlEntityInfo {
  /// Ключ в user_chat_index и chat_msgs.
  final String chatKey;
  /// Ключ узла в groups/channels (может отличаться от chatKey).
  final String id;
  final String root;
  final bool isChannel;
  final String name;
  final String? avatarUrl;
  final String description;
  final String slug;
  final bool isPublic;
  /// Владелец: owner_id, иначе admin_id.
  final String ownerId;
  /// Админ: admin_id, иначе owner_id.
  final String adminId;
  final Map<String, dynamic> raw;

  const SlEntityInfo({
    required this.chatKey,
    required this.id,
    required this.root,
    required this.isChannel,
    required this.name,
    this.avatarUrl,
    this.description = '',
    this.slug = '',
    this.isPublic = true,
    this.ownerId = '',
    this.adminId = '',
    this.raw = const {},
  });

  String get kind => isChannel ? 'channel' : 'group';
  String get fallbackName => isChannel ? 'Канал' : 'Группа';

  factory SlEntityInfo.fromData({
    required String id,
    required Map<String, dynamic> data,
    required bool isChannel,
    String? root,
    String? chatKey,
  }) {
    String str(dynamic v) => v == null ? '' : v.toString().trim();
    String firstOf(List<String> keys) {
      for (final k in keys) {
        final v = str(data[k]);
        if (v.isNotEmpty && v != 'null') return v;
      }
      return '';
    }

    final rawName = firstOf(['name', 'title', 'displayName', 'display_name']);
    var rawAvatar = firstOf([
      'avatar_url',
      'avatarUrl',
      'photo_url',
      'photoUrl',
      'photo',
      'avatar',
    ]);
    if (rawAvatar.startsWith('//')) rawAvatar = 'https:$rawAvatar';
    final slug = firstOf(['slug', 'username']);
    final owner = firstOf(['owner_id', 'ownerId']);
    final admin = firstOf(['admin_id', 'adminId']);
    final desc = firstOf(['description', 'desc', 'bio']);
    final pub = data['public'] != false &&
        data['is_public'] != false &&
        data['isPublic'] != false;
    return SlEntityInfo(
      chatKey: chatKey ?? slEntityIndexKeyFor(id, data, isChannel),
      id: id,
      root: root ?? (isChannel ? 'channels' : 'groups'),
      isChannel: isChannel,
      name: rawName.isNotEmpty ? rawName : (isChannel ? 'Канал' : 'Группа'),
      avatarUrl: rawAvatar.isEmpty ? null : rawAvatar,
      description: desc,
      slug: slug,
      isPublic: pub,
      // Эффективный владелец: admin_id (меняется при передаче прав),
      // иначе owner_id. Для старых записей без admin_id — owner_id.
      ownerId: admin.isNotEmpty ? admin : owner,
      adminId: admin.isNotEmpty ? admin : owner,
      raw: data,
    );
  }

  Profile toProfile([String? keyOverride]) => Profile(
        id: keyOverride ?? chatKey,
        firstName: name,
        username: slug.isNotEmpty ? slug : (isChannel ? 'channel' : 'group'),
        avatarUrl: avatarUrl,
        color: '#6D5DF6',
        bio: ownerId,
      );

  ChatPreview toChatPreview({String lastMessage = '', int lastAt = 0}) =>
      ChatPreview(
        chatKey: chatKey,
        peerId: id,
        peer: toProfile(),
        lastMessage: lastMessage.isNotEmpty ? lastMessage : fallbackName,
        lastAt: lastAt,
        isSaved: false,
        kind: kind,
      );
}

/// Ключ индекса/чата для узла группы/канала (как entityKeyFor на вебе).
String slEntityIndexKeyFor(String id, Map<String, dynamic> d, bool isChannel) {
  final type = (d['type'] ?? d['kind'] ?? '').toString().toLowerCase();
  if (isChannel) {
    final mobileStyle = d['slug'] != null ||
        d['admin_id'] != null ||
        d['is_public'] != null ||
        d['public'] != null;
    return (mobileStyle && !id.startsWith('c_')) ? 'c_$id' : id;
  }
  if (type.contains('channel')) return '';
  return id.startsWith('g_') ? id : 'g_$id';
}

final Map<String, SlEntityInfo?> _slEntityCache = {};
final Map<String, int> _slEntityCacheTs = {};
const int _slEntityCacheMs = 40000;

void slInvalidateEntityCache() {
  _slEntityCache.clear();
  _slEntityCacheTs.clear();
}

List<String> slEntityCandidates(String chatKey, [String? hint]) {
  final out = <String>[];
  void add(String v) {
    final s = v.trim();
    if (s.isEmpty) return;
    if (!out.contains(s)) out.add(s);
    if (s.startsWith('c_') || s.startsWith('g_')) {
      final st = s.substring(2);
      if (st.isNotEmpty && !out.contains(st)) out.add(st);
    }
  }

  add(chatKey);
  if (hint != null && hint.isNotEmpty) add(hint);
  return out;
}

/// Ищет группу/канал по ключу чата (c_<id>, g_<id>, веб g_<ms>_<uid6>) во
/// всех корнях: channels, groups, tables/channels, tables/groups.
/// Тип (канал/группа) определяется по корню и полю type.
Future<SlEntityInfo?> slResolveEntity(String chatKey,
    {String? entityIdHint, bool force = false}) async {
  final cacheKey = '$chatKey|${entityIdHint ?? ''}';
  final ts = _slEntityCacheTs[cacheKey];
  if (!force &&
      ts != null &&
      DateTime.now().millisecondsSinceEpoch - ts < _slEntityCacheMs) {
    return _slEntityCache[cacheKey];
  }
  final candidates = slEntityCandidates(chatKey, entityIdHint);
  const roots = <(String, bool)>[
    ('channels', true),
    ('groups', false),
    ('tables/channels', true),
    ('tables/groups', false),
  ];
  SlEntityInfo? found;
  for (final cand in candidates) {
    if (found != null) break;
    for (final r in roots) {
      try {
        final snap = await FirebaseDatabase.instance
            .ref('${r.$1}/$cand')
            .get()
            .timeout(const Duration(seconds: 6));
        if (!snap.exists || snap.value is! Map) continue;
        final data = Map<String, dynamic>.from(snap.value as Map);
        final type =
            (data['type'] ?? data['kind'] ?? '').toString().toLowerCase();
        var isChannel = r.$2;
        if (!r.$2 && type.contains('channel')) isChannel = true;
        found = SlEntityInfo.fromData(
          id: cand,
          data: data,
          isChannel: isChannel,
          root: r.$1,
          chatKey: chatKey,
        );
        break;
      } catch (_) {}
    }
  }
  _slEntityCache[cacheKey] = found;
  _slEntityCacheTs[cacheKey] = DateTime.now().millisecondsSinceEpoch;
  return found;
}

/// Удаляет узлы сущности во всех возможных корнях (channels/tables/channels
/// и зеркало groups с type=channel; для групп — groups/tables/groups).
Future<void> slDeleteEntityNodes(String id, bool isChannel) async {
  final paths = isChannel
      ? [
          'channels/$id',
          'tables/channels/$id',
          'groups/$id',
          'tables/groups/$id',
        ]
      : ['groups/$id', 'tables/groups/$id'];
  for (final p in paths) {
    try {
      if (isChannel &&
          (p.startsWith('groups') || p.startsWith('tables/groups'))) {
        final snap = await FirebaseDatabase.instance.ref(p).get();
        if (!snap.exists || snap.value is! Map) continue;
        final type =
            ((snap.value as Map)['type'] ?? '').toString().toLowerCase();
        if (!type.contains('channel')) continue;
      }
      await FirebaseDatabase.instance.ref(p).remove();
    } catch (_) {}
  }
}

/// Кнопка/плитка с «пружинным» нажатием (как в Telegram).
class _SLineTapScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  const _SLineTapScale({
    required this.child,
    this.onTap,
  });
  @override
  State<_SLineTapScale> createState() => _SLineTapScaleState();
}

class _SLineTapScaleState extends State<_SLineTapScale> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => setState(() => _down = true) : null,
      onTapUp: enabled ? (_) => setState(() => _down = false) : null,
      onTapCancel: enabled ? () => setState(() => _down = false) : null,
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.9 : 1.0,
        duration: Duration(milliseconds: _down ? 80 : 160),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

/// Нижняя панель навигации: сплошная, без размытия и «пружинок».
/// Активная вкладка выделяется акцентом, остальные — приглушённым цветом.
/// Фон панели продолжается под системной полосой жестов.
class _TgIosBottomBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onChanged;
  final Map<int, int> badges;
  const _TgIosBottomBar({
    required this.index,
    required this.onChanged,
    this.badges = const {},
  });

  static const _items = <(IconData, String)>[
    (Icons.people_alt_rounded, 'Контакты'),
    (Icons.phone_rounded, 'Звонки'),
    (Icons.chat_bubble_rounded, 'Чаты'),
    (Icons.settings_rounded, 'Настройки'),
  ];

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: themeCtrl,
      builder: (context, _) {
        final isTablet = slineIsTabletSplit(MediaQuery.sizeOf(context));
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        final barH = isTablet ? 52.0 : 56.0;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: themeCtrl.panel,
            border: Border(
              top: BorderSide(color: themeCtrl.line, width: 0.5),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: SizedBox(
              height: barH,
              child: Row(
                children: [
                  for (var i = 0; i < _items.length; i++)
                    Expanded(
                      child: _TgBottomTab(
                        icon: _items[i].$1,
                        label: _items[i].$2,
                        selected: index == i,
                        badge: badges[i] ?? 0,
                        compact: isTablet,
                        onTap: () => onChanged(i),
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

class _TgBottomTab extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final int badge;
  final bool compact;
  final VoidCallback onTap;
  const _TgBottomTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.badge,
    required this.compact,
    required this.onTap,
  });

  @override
  State<_TgBottomTab> createState() => _TgBottomTabState();
}

class _TgBottomTabState extends State<_TgBottomTab> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.selected;
    final color = on ? SLineColors.accentA : themeCtrl.muted;
    final iconSize = widget.compact ? 23.0 : 24.0;
    return Semantics(
      button: true,
      selected: on,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.onTap,
        child: AnimatedOpacity(
          opacity: _pressed ? 0.55 : 1,
          duration: const Duration(milliseconds: 90),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(widget.icon, size: iconSize, color: color),
                  if (widget.badge > 0)
                    Positioned(
                      top: -5,
                      left: 14,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 16),
                        height: 16,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: SLineColors.danger,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: themeCtrl.panel,
                            width: 1.5,
                          ),
                        ),
                        child: Text(
                          widget.badge > 99 ? '99+' : '${widget.badge}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                            height: 1.1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: widget.compact ? 2 : 3),
              Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(
                  fontSize: widget.compact ? 10.5 : 11,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                  letterSpacing: 0.1,
                  color: color,
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String dmPairKey(String a, String b) {
  final ids = [a, b]..sort();
  return '${ids[0]}_${ids[1]}';
}

/// Синхронизация списка чатов после отправки / входящего сообщения
class ChatListSync {
  static final ValueNotifier<String?> lastChatKey = ValueNotifier<String?>(null);

  /// Пишет чат в user_chat_index (свой всегда; собеседника — если rules позволяют)
  static Future<void> ensureIndexed({
    required String myUid,
    required String chatKey,
    String? peerUid,
  }) async {
    try {
      await FirebaseDatabase.instance
          .ref('user_chat_index/$myUid/$chatKey')
          .set(true)
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
    if (peerUid != null &&
        peerUid.isNotEmpty &&
        peerUid != myUid &&
        !chatKey.startsWith('g_') &&
        !chatKey.startsWith('c_')) {
      try {
        await FirebaseDatabase.instance
            .ref('user_chat_index/$peerUid/$chatKey')
            .set(true)
            .timeout(const Duration(seconds: 6));
      } catch (_) {}
    }
    lastChatKey.value = chatKey;
  }
}

DatabaseReference profilesRef() =>
    FirebaseDatabase.instance.ref('tables/profiles');
DatabaseReference chatMsgsRef(String key) =>
    FirebaseDatabase.instance.ref('chat_msgs/$key');

/// Глобальная тема
class ThemeController extends ChangeNotifier {
  bool light = true; // светлая тема по умолчанию
  Color bubbleMeA = SLineColors.accentA;
  Color bubbleMeB = SLineColors.accentB;
  Color? chatWallpaper; // null = стандартный фон
  int wallpaperIndex = 0;

  /// Обои как на вебе (градиенты + сплошные)
  static const wallpapers = <Color?>[
    null,
    Color(0xFFE8F0FE), // светло-синий
    Color(0xFFFCE8E6), // розовый
    Color(0xFFE6F4EA), // зелёный
    Color(0xFFF3E8FD), // фиолетовый
    Color(0xFFFFF8E1), // жёлтый
    Color(0xFFE0F7FA), // бирюза
    Color(0xFF1E293B), // slate (как grad web)
    Color(0xFF312E81), // indigo
    Color(0xFF164E63), // cyan dark
    Color(0xFF7C2D12), // orange dark
    Color(0xFF365314), // lime dark
    Color(0xFF0F172A), // deep
  ];

  static const wallpaperGrads = <List<Color>?>[
    null,
    [Color(0xFFE8F0FE), Color(0xFFD2E3FC)],
    [Color(0xFFFCE8E6), Color(0xFFFAD2CF)],
    [Color(0xFFE6F4EA), Color(0xFFCEEAD6)],
    [Color(0xFFF3E8FD), Color(0xFFE9D2FD)],
    [Color(0xFFFFF8E1), Color(0xFFFFECB3)],
    [Color(0xFFE0F7FA), Color(0xFFB2EBF2)],
    [Color(0xFF1E293B), Color(0xFF0F172A)],
    [Color(0xFF312E81), Color(0xFF1E1B4B)],
    [Color(0xFF164E63), Color(0xFF083344)],
    [Color(0xFF7C2D12), Color(0xFF431407)],
    [Color(0xFF365314), Color(0xFF1A2E05)],
    [Color(0xFF0F172A), Color(0xFF1E293B)],
  ];

  List<Color>? get wallpaperGradient {
    final i = wallpaperIndex.clamp(0, wallpaperGrads.length - 1);
    return wallpaperGrads[i];
  }

  void toggle() {
    light = !light;
    notifyListeners();
  }

  void setBubbleColors(Color a, Color b) {
    bubbleMeA = a;
    bubbleMeB = b;
    notifyListeners();
  }

  void setWallpaper(int index) {
    wallpaperIndex = index.clamp(0, wallpapers.length - 1);
    chatWallpaper = wallpapers[wallpaperIndex];
    notifyListeners();
  }

  Color get bg => light ? SLineColors.lBg : SLineColors.dBg;
  Color get panel => light ? SLineColors.lPanel : SLineColors.dPanel;
  Color get hover => light ? SLineColors.lHover : SLineColors.dHover;
  Color get text => light ? SLineColors.lText : SLineColors.dText;
  Color get muted => light ? SLineColors.lMuted : SLineColors.dMuted;
  Color get input => light ? SLineColors.lInput : SLineColors.dInput;
  Color get bubbleThem => light ? SLineColors.lBubble : SLineColors.dBubble;
  Color get line =>
      light ? const Color(0x14000000) : const Color(0x1AFFFFFF);
  Color get chatBg => chatWallpaper ?? bg;
}

final themeCtrl = ThemeController();

// ── Backblaze B2 через Cloudflare Worker (как на веб-версии SLine) ──
// Ключи B2 НЕ лежат в клиенте — их выдаёт прокси Worker.
// PROXY: https://old-band-f00b.dimasik-228-dima-super.workers.dev
class B2Storage {
  static const proxyUrl =
      'https://old-band-f00b.dimasik-228-dima-super.workers.dev';
  static const bucketName = 'sline-media';

  static String? _authToken;
  static String? _apiUrl;
  static String? _downloadUrl;
  static String? _uploadUrl;
  static String? _uploadAuth;
  static String? _accountId;
  static String? _bucketId;
  static String _bucket = bucketName;
  static DateTime? _authAt;
  static final Map<String, (String, DateTime)> _dlCache = {};
  /// Если workers.dev недоступен (часто в РФ) — не ждём таймаут
  /// на каждой загрузке, а сразу идём в публичные хосты.
  static DateTime? _proxyDownUntil;

  /// Получить upload URL + auth через Cloudflare Worker (как на вебе).
  static Future<void> _authorize() async {
    if (_uploadUrl != null &&
        _authAt != null &&
        DateTime.now().difference(_authAt!) < const Duration(minutes: 45)) {
      return;
    }
    String idToken = '';
    try {
      final u = FirebaseAuth.instance.currentUser;
      if (u != null) idToken = await u.getIdToken() ?? '';
    } catch (_) {}

    final res = await http
        .post(
          Uri.parse('$proxyUrl/api/b2/upload-url'),
          headers: {
            'Content-Type': 'application/json',
            if (idToken.isNotEmpty) 'Authorization': 'Bearer $idToken',
          },
        )
        .timeout(const Duration(seconds: 8));

    if (res.statusCode != 200) {
      throw Exception('B2 proxy ${res.statusCode}: ${res.body}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    _apiUrl = data['apiUrl'] as String?;
    _authToken = data['authorizationToken'] as String?;
    _downloadUrl = data['downloadUrl'] as String?;
    _uploadUrl = data['uploadUrl'] as String?;
    _uploadAuth = (data['uploadAuthorizationToken'] ??
        data['authorizationToken']) as String?;
    _accountId = (data['accountId'] ?? data['account_id'])?.toString();
    if (data['bucketName'] != null) _bucket = data['bucketName'].toString();
    if (data['bucketId'] != null) _bucketId = data['bucketId'].toString();
    _authAt = DateTime.now();
    if (_uploadUrl == null || _uploadAuth == null) {
      throw Exception('B2 proxy: нет uploadUrl');
    }
  }

  static Future<String?> _resolveBucketId() async {
    if (_bucketId != null) return _bucketId;
    await _authorize();
    if (_apiUrl == null || _authToken == null) return null;
    if (_accountId == null) return null;
    try {
      final res = await http
          .post(
            Uri.parse('$_apiUrl/b2api/v2/b2_list_buckets'),
            headers: {
              'Authorization': _authToken!,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'accountId': _accountId}),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final buckets = (data['buckets'] as List?) ?? [];
      Map? found;
      for (final b in buckets) {
        if (b is Map && b['bucketName'] == _bucket) {
          found = b;
          break;
        }
      }
      if (found == null && buckets.isNotEmpty && buckets.first is Map) {
        found = buckets.first as Map;
      }
      if (found == null) return null;
      _bucketId = found['bucketId']?.toString();
      if (found['bucketName'] != null) {
        _bucket = found['bucketName'].toString();
      }
      return _bucketId;
    } catch (_) {
      return null;
    }
  }

  /// Из URL B2 достаём имя файла: .../file/sline-media/path/to/file.jpg
  static String? _fileNameFromUrl(String url) {
    final u = url.trim();
    final markers = [
      '/file/$_bucket/',
      '/file/$bucketName/',
      '/file/sline-media/',
      '/file/',
    ];
    for (final m in markers) {
      final i = u.indexOf(m);
      if (i >= 0) {
        var name = u.substring(i + m.length);
        final q = name.indexOf('?');
        if (q >= 0) name = name.substring(0, q);
        try {
          name = Uri.decodeFull(name);
        } catch (_) {}
        if (name.isNotEmpty) return name;
      }
    }
    return null;
  }

  static bool isB2Url(String url) {
    final low = url.toLowerCase();
    return low.contains('backblazeb2.com') ||
        low.contains('backblaze.com') ||
        low.contains('/file/sline-media/') ||
        low.contains('/file/${_bucket.toLowerCase()}/') ||
        low.contains('sline-media');
  }

  /// Private B2 → временный signed URL через Cloudflare Worker
  static Future<String> resolveDownloadUrl(String url) async {
    final raw = url.trim();
    if (raw.isEmpty || !raw.startsWith('http')) return raw;
    if (!isB2Url(raw)) return raw;
    // Уже с Authorization=
    if (raw.contains('Authorization=')) return raw;

    final cached = _dlCache[raw];
    if (cached != null &&
        DateTime.now().isBefore(cached.$2.subtract(const Duration(minutes: 5)))) {
      return cached.$1;
    }

    final fileName = _fileNameFromUrl(raw);
    try {
      String idToken = '';
      try {
        final u = FirebaseAuth.instance.currentUser;
        if (u != null) idToken = await u.getIdToken() ?? '';
      } catch (_) {}

      final res = await http
          .post(
            Uri.parse('$proxyUrl/api/b2/download-url'),
            headers: {
              'Content-Type': 'application/json',
              if (idToken.isNotEmpty) 'Authorization': 'Bearer $idToken',
            },
            body: jsonEncode({
              'url': raw,
              if (fileName != null) 'fileName': fileName,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final signed = (data['url'] ?? '').toString();
        if (signed.startsWith('http')) {
          _dlCache[raw] =
              (signed, DateTime.now().add(const Duration(days: 6)));
          return signed;
        }
      }
    } catch (_) {}
    return raw;
  }

  static Future<String> uploadFile(File file, String folder, String uid) async {
    Object? lastErr;
    var large = folder.contains('video') || folder.contains('circle');
    try {
      large = large || await file.length() > 2 * 1024 * 1024;
    } catch (_) {}

    // 1) B2 через Cloudflare proxy. workers.dev в некоторых сетях
    // недоступен: не тратим таймаут на каждую отправку.
    final proxyDown =
        _proxyDownUntil != null && DateTime.now().isBefore(_proxyDownUntil!);
    if (!proxyDown) {
      try {
        return await _uploadB2(file, folder, uid)
            .timeout(Duration(seconds: large ? 180 : 60));
      } catch (e) {
        lastErr = e;
        _proxyDownUntil = DateTime.now().add(const Duration(minutes: 10));
      }
    } else {
      lastErr = 'B2 proxy недоступен';
    }

    // 2) публичные хосты (litterbox / catbox / gofile / tmpfiles / 0x0)
    try {
      final url = await MediaFallbacks.upload(file, large: large)
          .timeout(Duration(seconds: large ? 420 : 150));
      if (url != null && url.startsWith('http')) return url;
      lastErr = 'резервные серверы не приняли файл';
    } catch (e) {
      lastErr = e;
    }
    throw Exception('Не удалось загрузить файл: $lastErr');
  }

  /// Аватарка: B2 → public hosts → data:image (всегда что-то сохранится)
  static Future<String> uploadAvatar(File file, String uid) async {
    try {
      return await uploadFile(file, 'avatars', uid)
          .timeout(const Duration(seconds: 35));
    } catch (_) {}
    // Fallback: base64 data URL (для маленьких JPEG из picker quality:70)
    final bytes = await file.readAsBytes();
    if (bytes.length > 180000) {
      throw Exception(
          'Файл слишком большой для офлайн-загрузки. Проверьте интернет.');
    }
    final b64 = base64Encode(bytes);
    final mime = file.path.toLowerCase().endsWith('.png')
        ? 'image/png'
        : 'image/jpeg';
    return 'data:$mime;base64,$b64';
  }

  static Future<String> _uploadB2(File file, String folder, String uid) async {
    await _authorize();
    final bytes = await file.readAsBytes();
    final sha = sha1.convert(bytes).toString();
    var ext = file.path.contains('.')
        ? file.path.split('.').last.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')
        : 'bin';
    if (folder.contains('circle') || folder.contains('video')) {
      if (ext.isEmpty || ext == 'bin' || ext.length > 5) ext = 'mp4';
    }
    if (folder.contains('voice') && (ext == 'bin' || ext.isEmpty)) ext = 'm4a';
    if (folder.contains('avatar') &&
        (ext == 'bin' || ext.isEmpty || ext.length > 5)) {
      ext = 'jpg';
    }
    final name =
        '$folder/$uid/${DateTime.now().millisecondsSinceEpoch}_${sha.substring(0, 8)}.$ext';
    final encodedName =
        name.split('/').map(Uri.encodeComponent).join('/');

    String contentType = 'application/octet-stream';
    final low = file.path.toLowerCase();
    if (low.endsWith('.jpg') || low.endsWith('.jpeg')) {
      contentType = 'image/jpeg';
    } else if (low.endsWith('.png')) {
      contentType = 'image/png';
    } else if (low.endsWith('.gif')) {
      contentType = 'image/gif';
    } else if (low.endsWith('.webp')) {
      contentType = 'image/webp';
    } else if (low.endsWith('.mp4') ||
        low.endsWith('.mov') ||
        folder.contains('circle') ||
        folder.contains('video')) {
      contentType = 'video/mp4';
    } else if (low.endsWith('.webm')) {
      contentType = 'video/webm';
    } else if (low.endsWith('.m4a') ||
        low.endsWith('.aac') ||
        folder.contains('voice')) {
      contentType = 'audio/mp4';
    } else if (low.endsWith('.mp3')) {
      contentType = 'audio/mpeg';
    } else if (folder.contains('avatar') || folder.contains('image')) {
      contentType = 'image/jpeg';
    }

    // Retry upload URL once on 401
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        _authAt = null;
        _uploadUrl = null;
        await _authorize();
      }
      final up = await http
          .post(
            Uri.parse(_uploadUrl!),
            headers: {
              'Authorization': _uploadAuth!,
              'X-Bz-File-Name': encodedName,
              'Content-Type': contentType,
              'X-Bz-Content-Sha1': sha,
              'Content-Length': '${bytes.length}',
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 120));
      if (up.statusCode == 200) {
        final base = _downloadUrl ?? 'https://f005.backblazeb2.com';
        return '$base/file/$bucketName/$name';
      }
      if (up.statusCode == 401 || up.statusCode == 408 || up.statusCode >= 500) {
        continue;
      }
      throw Exception('B2 upload ${up.statusCode}: ${up.body}');
    }
    throw Exception('B2 upload failed after retry');
  }
}

/// Запасные публичные хосты. Порядок: сначала те, что реально работают
/// из РФ (0x0.st отключил загрузки — он последний).
class MediaFallbacks {
  static Future<String?> upload(File file, {bool large = false}) async {
    final t = Duration(seconds: large ? 120 : 40);
    for (final fn in [_litterbox, _catbox, _gofile, _tmpfiles, _zeroX0]) {
      try {
        final u =
            await fn(file, t).timeout(t + const Duration(seconds: 15));
        if (u != null && u.startsWith('http')) return u;
      } catch (_) {}
    }
    return null;
  }

  static Future<String?> _catbox(File file, Duration t) async {
    final req = http.MultipartRequest(
        'POST', Uri.parse('https://catbox.moe/user/api.php'));
    req.fields['reqtype'] = 'fileupload';
    req.files.add(await http.MultipartFile.fromPath('fileToUpload', file.path));
    final res = await req.send().timeout(t);
    final body = await res.stream.bytesToString().timeout(t);
    if (res.statusCode == 200 && body.trim().startsWith('http')) {
      return body.trim();
    }
    return null;
  }

  static Future<String?> _litterbox(File file, Duration t) async {
    final req = http.MultipartRequest('POST',
        Uri.parse('https://litterbox.catbox.moe/resources/internals/api.php'));
    req.fields['reqtype'] = 'fileupload';
    req.fields['time'] = '72h';
    req.files.add(await http.MultipartFile.fromPath('fileToUpload', file.path));
    final res = await req.send().timeout(t);
    final body = await res.stream.bytesToString().timeout(t);
    if (res.statusCode == 200 && body.trim().startsWith('http')) {
      return body.trim();
    }
    return null;
  }

  static Future<String?> _zeroX0(File file, Duration t) async {
    final req = http.MultipartRequest('POST', Uri.parse('https://0x0.st'));
    req.files.add(await http.MultipartFile.fromPath('file', file.path));
    final res = await req.send().timeout(t);
    final body = await res.stream.bytesToString().timeout(t);
    if (res.statusCode == 200 && body.trim().startsWith('http')) {
      return body.trim();
    }
    return null;
  }

  static Future<String?> _tmpfiles(File file, Duration t) async {
    final req = http.MultipartRequest(
        'POST', Uri.parse('https://tmpfiles.org/api/v1/upload'));
    req.files.add(await http.MultipartFile.fromPath('file', file.path));
    final res = await req.send().timeout(t);
    final body = await res.stream.bytesToString().timeout(t);
    if (res.statusCode != 200) return null;
    try {
      final j = jsonDecode(body) as Map<String, dynamic>;
      var url = (j['data'] as Map?)?['url'] as String?;
      if (url == null) return null;
      url = url.replaceFirst('tmpfiles.org/', 'tmpfiles.org/dl/');
      return url;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _gofile(File file, Duration t) async {
    try {
      final srvRes = await http
          .get(Uri.parse('https://api.gofile.io/servers'))
          .timeout(const Duration(seconds: 8));
      if (srvRes.statusCode != 200) return null;
      final sj = jsonDecode(srvRes.body) as Map<String, dynamic>;
      final servers = (sj['data'] as Map?)?['servers'] as List? ?? [];
      if (servers.isEmpty) return null;
      final server = (servers.first as Map)['name'] as String? ?? '';
      if (server.isEmpty) return null;
      final req = http.MultipartRequest(
          'POST', Uri.parse('https://$server.gofile.io/uploadFile'));
      req.files.add(await http.MultipartFile.fromPath('file', file.path));
      final res = await req.send().timeout(t);
      final body = await res.stream.bytesToString().timeout(t);
      if (res.statusCode != 200) return null;
      final uj = jsonDecode(body) as Map<String, dynamic>;
      if (uj['status'] != 'ok') return null;
      final d = uj['data'] as Map<String, dynamic>?;
      if (d == null) return null;
      final url = (d['directLink'] ?? d['downloadPage']) as String?;
      if (url != null && url.startsWith('http')) return url;
      final fid = d['fileId'] as String?;
      if (fid != null) return 'https://gofile.io/d/$fid';
    } catch (_) {}
    return null;
  }
}


@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // фон: система сама покажет notification payload
}

Future<void> setupPushNotifications(User user) async {
  await oneSignalLogin(user);
  // ntfy как запасной канал, пока приложение открыто
  try {
    await NtfyListener.start(user.uid);
  } catch (_) {}
}


// ── OneSignal (пуши без Firebase Blaze) ──────────────────────
// 1) https://onesignal.com → New App → Google Android
// 2) App ID и REST API Key вставить сюда:
class OneSignalConfig {
  // App ID нужен SDK на клиенте (это не секрет). REST API Key — ТОЛЬКО в Cloudflare Worker.
  static const appId = '2630be0e-9fbd-4750-8d65-b50232a7eb27';
  static const proxyUrl =
      'https://old-band-f00b.dimasik-228-dima-super.workers.dev';
}


/// На переднем плане — только in-app, в фоне — системные пуши
class SLineAppLifecycle {
  static final ValueNotifier<bool> foreground = ValueNotifier<bool>(true);
  static final ValueNotifier<SLineInAppNote?> inAppNote =
      ValueNotifier<SLineInAppNote?>(null);

  static void setForeground(bool v) => foreground.value = v;
  static bool get isForeground => foreground.value;

  static void showInApp(String title, String body, {String? chatKey}) {
    inAppNote.value = SLineInAppNote(
      title: title,
      body: body,
      chatKey: chatKey,
      id: DateTime.now().millisecondsSinceEpoch,
    );
  }

  static void clearInApp() => inAppNote.value = null;
}

class SLineInAppNote {
  final String title;
  final String body;
  final String? chatKey;
  final int id;
  SLineInAppNote({
    required this.title,
    required this.body,
    this.chatKey,
    required this.id,
  });
}

Future<void> initOneSignal() async {
  if (OneSignalConfig.appId.startsWith('YOUR_')) return;
  OneSignal.Debug.setLogLevel(OSLogLevel.warn);
  OneSignal.initialize(OneSignalConfig.appId);
  await OneSignal.Notifications.requestPermission(true);

  // Пока приложение открыто — не показываем системный баннер, только in-app
  try {
    OneSignal.Notifications.addForegroundWillDisplayListener((event) {
      try {
        if (SLineAppLifecycle.isForeground) {
          event.preventDefault();
          final n = event.notification;
          final title = n.title ?? 'SLine';
          final body = n.body ?? '';
          String? chatKey;
          try {
            final data = n.additionalData;
            if (data != null && data['chat_key'] != null) {
              chatKey = data['chat_key'].toString();
            }
          } catch (_) {}
          SLineAppLifecycle.showInApp(title, body, chatKey: chatKey);
        }
        // если в фоне — listener не вызывается, система сама покажет
      } catch (_) {}
    });
  } catch (_) {}
}

Future<void> oneSignalLogin(User user) async {
  if (OneSignalConfig.appId.startsWith('YOUR_')) return;
  try {
    await OneSignal.login(user.uid);
    final subId = OneSignal.User.pushSubscription.id;
    final data = {
      'provider': 'onesignal',
      'onesignal_id': subId,
      'external_id': user.uid,
      'user_id': user.uid,
      'platform': Platform.isIOS ? 'ios' : 'android',
      'updated_at': DateTime.now().toIso8601String(),
    };
    try {
      await FirebaseDatabase.instance.ref('fcm_tokens/${user.uid}').set(data);
    } catch (_) {}
    try {
      await FirebaseDatabase.instance
          .ref('tables/push_subscriptions/${user.uid}')
          .set({...data, 'id': user.uid});
    } catch (_) {}
  } catch (_) {}
}

/// Пуш: OneSignal (основной) + ntfy fallback.
Future<void> enqueuePushNotify({
  required String toUid,
  required String title,
  required String body,
  String? chatKey,
}) async {
  if (toUid.isEmpty) return;

  // 1) OneSignal через Cloudflare Worker (REST key НЕ в клиенте)
  if (!OneSignalConfig.appId.startsWith('YOUR_')) {
    try {
      final user = FirebaseAuth.instance.currentUser;
      final idToken = await user?.getIdToken();
      if (idToken != null && idToken.isNotEmpty) {
        final res = await http
            .post(
              Uri.parse('${OneSignalConfig.proxyUrl}/api/onesignal/notify'),
              headers: {
                'Content-Type': 'application/json; charset=utf-8',
                'Authorization': 'Bearer $idToken',
              },
              body: jsonEncode({
                'to_uid': toUid,
                'title': title,
                'body': body,
                'chat_key': chatKey ?? '',
              }),
            )
            .timeout(const Duration(seconds: 5));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          return;
        }
      }
    } catch (_) {}
  }

  // 2) ntfy fallback
  try {
    await http.post(
      Uri.parse('https://ntfy.sh/sline-$toUid'),
      headers: {
        'Title': 'SLine',
        'Priority': 'high',
        'Tags': 'speech_balloon',
        'Content-Type': 'text/plain; charset=utf-8',
      },
      body: utf8.encode('$title: $body'),
    ).timeout(const Duration(seconds: 5));
  } catch (_) {}
}

/// Слушатель ntfy (пока приложение открыто / в фоне с частичной поддержкой).
class NtfyListener {
  static http.Client? _client;
  static StreamSubscription<String>? _sub;
  static void Function(String title, String body)? onMessage;

  static Future<void> start(String uid) async {
    await stop();
    final topic = 'sline-$uid';
    _client = http.Client();
    try {
      final req = http.Request(
        'GET',
        Uri.parse('https://ntfy.sh/$topic/json'),
      );
      final res = await _client!.send(req);
      _sub = res.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (line.trim().isEmpty) return;
        try {
          final j = jsonDecode(line) as Map<String, dynamic>;
          if (j['event'] != 'message') return;
          final title = (j['title'] ?? 'SLine').toString();
          final body = (j['message'] ?? '').toString();
          if (SLineAppLifecycle.isForeground) {
            SLineAppLifecycle.showInApp(title, body);
          }
          onMessage?.call(title, body);
        } catch (_) {}
      }, onError: (_) {}, onDone: () {});
    } catch (_) {}
  }

  static Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _client?.close();
    _client = null;
  }
}



/// Простой файловый лог отладки (оverflow и т.п.) в Documents
class _SLineDebugLog {
  static Future<void> append(String line) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/sline_layout_debug.log');
      final ts = DateTime.now().toIso8601String();
      await f.writeAsString('$ts $line\n',
          mode: FileMode.append, flush: false);
    } catch (_) {}
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SLineDeepLinks.init();
  // Оверфлоу/ошибки рендера пишем в файл с именем виджета — чтобы находить виновника
  FlutterError.onError = (details) {
    try {
      final msg = details.exception.toString();
      if (msg.contains('overflowed') || msg.contains('RenderFlex')) {
        final ctx = details.context?.toString() ?? '';
        _SLineDebugLog.append('LAYOUT: $ctx :: ${msg.split('\n').first}');
      }
    } catch (_) {}
    FlutterError.presentError(details);
  };
  try {
    await LiquidGlassShaders.ensureLoaded();
  try { await LiquidGlassWidgets.initialize(); } catch (_) {}
  } catch (_) {}
  try {
    // На Skia/Web — lite (frost), на Impeller — полная рефракция
    LiquidGlassEngine.liteGlassOnSkia = true;
  } catch (_) {}
  String? initError;
  // iOS часто уже инициализирует Firebase из GoogleService-Info.plist —
  // повторный initializeApp даёт [core/duplicate-app].
  try {
    if (Firebase.apps.isEmpty) {
      if (Platform.isIOS) {
        // Берём конфиг из GoogleService-Info.plist (без android appId)
        await Firebase.initializeApp().timeout(
          const Duration(seconds: 15),
          onTimeout: () => throw Exception('Firebase timeout'),
        );
      } else {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: 'AIzaSyDyF5921HWi5_keJdHXcle6iOWMxccCdU0',
            appId: '1:144193056770:android:37396dd4931fbe7f79771b',
            messagingSenderId: '144193056770',
            projectId: 'sline-chat',
            databaseURL: 'https://sline-chat-default-rtdb.firebaseio.com',
            storageBucket: 'sline-chat.firebasestorage.app',
          ),
        ).timeout(const Duration(seconds: 15),
            onTimeout: () => throw Exception('Firebase timeout'));
      }
    }
  } catch (e) {
    final s = e.toString();
    // duplicate-app — не ошибка, Firebase уже готов
    if (!s.contains('duplicate-app') && !s.contains('already exists')) {
      initError = s;
    }
  }
  try {
    await initOneSignal();
  } catch (_) {}
  runApp(LiquidGlassWidgets.wrap(
    child: SLineApp(initError: initError),
    brightnessResolver: Theme.maybeBrightnessOf,
  ));
}

class SLineApp extends StatelessWidget {
  final String? initError;
  const SLineApp({super.key, this.initError});
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: themeCtrl,
      builder: (_, __) {
        final light = themeCtrl.light;
        SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness:
              light ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: themeCtrl.bg,
        ));
        final cs = light
            ? ColorScheme.light(
                primary: SLineColors.accentA,
                onPrimary: Colors.white,
                secondary: SLineColors.accentB,
                onSecondary: Colors.white,
                surface: themeCtrl.panel,
                onSurface: themeCtrl.text,
                error: SLineColors.danger,
              )
            : ColorScheme.dark(
                primary: SLineColors.accentA,
                onPrimary: Colors.white,
                secondary: SLineColors.accentB,
                onSecondary: Colors.white,
                surface: themeCtrl.panel,
                onSurface: themeCtrl.text,
                error: SLineColors.danger,
              );
        return MaterialApp(
          title: 'SLine',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: light ? Brightness.light : Brightness.dark,
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: _SLinePageTransitionsBuilder(),
                TargetPlatform.iOS: _SLinePageTransitionsBuilder(),
                TargetPlatform.windows: _SLinePageTransitionsBuilder(),
                TargetPlatform.linux: _SLinePageTransitionsBuilder(),
                TargetPlatform.macOS: _SLinePageTransitionsBuilder(),
              },
            ),
            scaffoldBackgroundColor: themeCtrl.bg,
            canvasColor: themeCtrl.bg,
            primaryColor: SLineColors.accentA,
            fontFamily: null,
            colorScheme: cs,
            useMaterial3: true,
            splashFactory: InkSparkle.splashFactory,
            dividerTheme: DividerThemeData(
              color: themeCtrl.line,
              thickness: 0.7,
              space: 1,
            ),
            appBarTheme: AppBarTheme(
              backgroundColor: themeCtrl.panel,
              foregroundColor: themeCtrl.text,
              elevation: 0,
              scrolledUnderElevation: 0.5,
              centerTitle: true,
              iconTheme: IconThemeData(color: SLineColors.accentA, size: 24),
              actionsIconTheme:
                  IconThemeData(color: SLineColors.accentA, size: 24),
              titleTextStyle: TextStyle(
                color: themeCtrl.text,
                fontSize: 17.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
              surfaceTintColor: Colors.transparent,
              shadowColor: Colors.black.withValues(alpha: 0.08),
            ),
            cardTheme: CardThemeData(
              elevation: 0,
              color: themeCtrl.panel,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            listTileTheme: ListTileThemeData(
              iconColor: SLineColors.accentA,
              textColor: themeCtrl.text,
              titleTextStyle: TextStyle(
                  color: themeCtrl.text,
                  fontSize: 16,
                  fontWeight: FontWeight.w500),
              subtitleTextStyle:
                  TextStyle(color: themeCtrl.muted, fontSize: 13),
              shape: const RoundedRectangleBorder(),
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: themeCtrl.input,
              hintStyle: TextStyle(color: themeCtrl.muted),
              labelStyle: TextStyle(color: themeCtrl.muted),
              prefixIconColor: themeCtrl.muted,
              suffixIconColor: themeCtrl.muted,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                      color: SLineColors.accentA, width: 1.6)),
              errorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                      color: SLineColors.danger, width: 1.2)),
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14, vertical: 14),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                backgroundColor: SLineColors.accentA,
                foregroundColor: Colors.white,
                elevation: 0,
                minimumSize: const Size(64, 48),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                textStyle: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 15.5),
              ),
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                backgroundColor: SLineColors.accentA,
                foregroundColor: Colors.white,
                elevation: 0,
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                textStyle: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 15.5),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                foregroundColor: SLineColors.accentA,
                side: BorderSide(
                    color: SLineColors.accentA.withValues(alpha: 0.45)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                textStyle: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 15),
              ),
            ),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                foregroundColor: SLineColors.accentA,
                textStyle: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 15),
              ),
            ),
            dialogTheme: DialogThemeData(
              backgroundColor: themeCtrl.panel,
              surfaceTintColor: Colors.transparent,
              elevation: 12,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              titleTextStyle: TextStyle(
                  color: themeCtrl.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w700),
              contentTextStyle: TextStyle(
                  color: themeCtrl.text, fontSize: 15, height: 1.35),
            ),
            bottomSheetTheme: BottomSheetThemeData(
              backgroundColor: themeCtrl.panel,
              modalBackgroundColor: themeCtrl.panel,
              surfaceTintColor: Colors.transparent,
              elevation: 12,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
              ),
            ),
            snackBarTheme: SnackBarThemeData(
              behavior: SnackBarBehavior.floating,
              backgroundColor: light
                  ? themeCtrl.panel
                  : const Color(0xFF2B3A4A),
              contentTextStyle: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            ),
            popupMenuTheme: PopupMenuThemeData(
              color: themeCtrl.panel,
              surfaceTintColor: Colors.transparent,
              elevation: 8,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              textStyle:
                  TextStyle(color: themeCtrl.text, fontSize: 15),
            ),
            checkboxTheme: CheckboxThemeData(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4)),
              side: BorderSide(color: themeCtrl.muted, width: 1.5),
              fillColor: WidgetStateProperty.resolveWith((s) =>
                  s.contains(WidgetState.selected)
                      ? SLineColors.accentA
                      : Colors.transparent),
            ),
            switchTheme: SwitchThemeData(
              thumbColor: const WidgetStatePropertyAll(Colors.white),
              trackColor: WidgetStateProperty.resolveWith((s) =>
                  s.contains(WidgetState.selected)
                      ? SLineColors.accentA
                      : themeCtrl.muted.withValues(alpha: 0.35)),
              trackOutlineColor:
                  const WidgetStatePropertyAll(Colors.transparent),
            ),
            progressIndicatorTheme: const ProgressIndicatorThemeData(
              color: SLineColors.accentA,
            ),
            tabBarTheme: TabBarThemeData(
              labelColor: SLineColors.accentA,
              unselectedLabelColor: themeCtrl.muted,
              indicatorColor: SLineColors.accentA,
              dividerColor: Colors.transparent,
            ),
            chipTheme: ChipThemeData(
              backgroundColor: themeCtrl.input,
              selectedColor: SLineColors.accentA,
              side: BorderSide.none,
              labelStyle: TextStyle(color: themeCtrl.text, fontSize: 13.5),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
          home: initError != null
              ? _Err(initError!)
              : const AuthGate(),
        );
      },
    );
  }
}

class _SLinePageTransitionsBuilder extends PageTransitionsBuilder {
  const _SLinePageTransitionsBuilder();
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context,
      Animation<double> animation, Animation<double> secondaryAnimation,
      Widget child) {
    final curved =
        CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    final back =
        CurvedAnimation(parent: secondaryAnimation, curve: Curves.easeOutCubic);
    // как в Telegram: новый экран въезжает справа, старый уезжает влево
    return SlideTransition(
      position: Tween<Offset>(
              begin: const Offset(1, 0), end: Offset.zero)
          .animate(curved),
      child: SlideTransition(
        position: Tween<Offset>(
                begin: Offset.zero, end: const Offset(-0.25, 0))
            .animate(back),
        child: child,
      ),
    );
  }
}

class _Err extends StatelessWidget {
  final String m;
  const _Err(this.m);
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
            child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Ошибка:\n$m',
              textAlign: TextAlign.center,
              style: const TextStyle(color: SLineColors.danger)),
        )),
      );
}

/// Пока true — после пароля ждём код SLine, MainShell не открываем
class SLineAuthLock {
  /// true = ждём код SLine (экран SLineCodeGate)
  static final ValueNotifier<bool> pendingCode = ValueNotifier<bool>(false);
  /// ВРЕМЕННО: вход/регистрация без подтверждений. Поставить false, чтобы вернуть.
  static const bool skipAuthConfirmations = true;
  /// true = не уходим с LoginScreen, пока идёт вход/регистрация
  static final ValueNotifier<bool> holdLogin = ValueNotifier<bool>(false);
}

/// Флаг «нужен код» в RTDB — переживает перезапуск приложения
Future<void> slSetAwaitingLoginCode(String uid, bool awaiting) async {
  try {
    await FirebaseDatabase.instance.ref('sessions/$uid/awaiting_code').set(
      awaiting
          ? {
              'v': true,
              'at': DateTime.now().millisecondsSinceEpoch,
            }
          : null,
    );
  } catch (_) {}
  SLineAuthLock.pendingCode.value = awaiting;
}

Future<bool> slIsAwaitingLoginCode(String uid) async {
  try {
    final s = await FirebaseDatabase.instance.ref('sessions/$uid/awaiting_code').get();
    if (s.exists && s.value is Map) {
      final m = Map<String, dynamic>.from(s.value as Map);
      if (m['v'] == true) return true;
    }
    if (s.exists && s.value == true) return true;
  } catch (_) {}
  return SLineAuthLock.pendingCode.value;
}


/// Локальный список аккаунтов (переключение как в TG)
class SLineSavedAccount {
  final String uid;
  final String login; // email или phone@synthetic
  final String password;
  final String label;
  final String? avatarUrl;
  SLineSavedAccount({
    required this.uid,
    required this.login,
    required this.password,
    required this.label,
    this.avatarUrl,
  });
  Map<String, dynamic> toJson() => {
        'uid': uid,
        'login': login,
        'password': password,
        'label': label,
        if (avatarUrl != null) 'avatarUrl': avatarUrl,
      };
  factory SLineSavedAccount.fromJson(Map m) => SLineSavedAccount(
        uid: (m['uid'] ?? '').toString(),
        login: (m['login'] ?? '').toString(),
        password: (m['password'] ?? '').toString(),
        label: (m['label'] ?? m['login'] ?? 'Аккаунт').toString(),
        avatarUrl: m['avatarUrl']?.toString(),
      );
}

class SLineAccounts {
  static const _fileName = 'sline_accounts_v1.json';
  static List<SLineSavedAccount> cache = [];

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  static Future<List<SLineSavedAccount>> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) {
        cache = [];
        return cache;
      }
      final raw = jsonDecode(await f.readAsString());
      if (raw is List) {
        cache = raw
            .whereType<Map>()
            .map((e) => SLineSavedAccount.fromJson(Map<String, dynamic>.from(e)))
            .where((a) => a.login.isNotEmpty && a.password.isNotEmpty)
            .toList();
      }
    } catch (_) {
      cache = [];
    }
    return cache;
  }

  static Future<void> save(List<SLineSavedAccount> list) async {
    cache = list;
    try {
      final f = await _file();
      await f.writeAsString(
          jsonEncode(list.map((e) => e.toJson()).toList()),
          flush: true);
    } catch (_) {}
  }

  static Future<void> upsert({
    required String uid,
    required String login,
    required String password,
    String? label,
    String? avatarUrl,
  }) async {
    final list = await load();
    final i = list.indexWhere((a) => a.uid == uid || a.login == login);
    final acc = SLineSavedAccount(
      uid: uid,
      login: login,
      password: password,
      label: label ?? login,
      avatarUrl: avatarUrl,
    );
    if (i >= 0) {
      list[i] = acc;
    } else {
      list.add(acc);
    }
    await save(list);
  }

  static Future<void> removeUid(String uid) async {
    final list = await load();
    list.removeWhere((a) => a.uid == uid);
    await save(list);
  }

  static Future<bool> switchTo(SLineSavedAccount acc) async {
    try {
      SLineAuthLock.holdLogin.value = true;
      SLineAuthLock.pendingCode.value = false;
      try {
        await FirebaseAuth.instance.signOut();
      } catch (_) {}
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: acc.login,
        password: acc.password,
      );
      final u = FirebaseAuth.instance.currentUser;
      if (u != null) {
        await slTouchUserSession(u.uid);
        // код при наличии других сессий
        try {
          if (!SLineAuthLock.skipAuthConfirmations && await slNeedSLineCode(u.uid)) {
            SLineAuthLock.pendingCode.value = true;
          }
        } catch (_) {}
      }
      SLineAuthLock.holdLogin.value = false;
      return true;
    } catch (e) {
      SLineAuthLock.holdLogin.value = false;
      SLineAuthLock.pendingCode.value = false;
      return false;
    }
  }
}


/// Deep links: https://sline-chat.web.app/@username и sline://open?u=username
/// (Android: MethodChannel «sline/deeplink», см. MainActivity.kt)
class SLineDeepLinks {
  static const MethodChannel _ch = MethodChannel('sline/deeplink');
  static final ValueNotifier<String?> pending = ValueNotifier<String?>(null);
  static bool _inited = false;

  static void init() {
    if (_inited) return;
    _inited = true;
    try {
      _ch.setMethodCallHandler((call) async {
        if (call.method == 'onLink') {
          final u = parseUsername(call.arguments?.toString() ?? '');
          if (u != null) pending.value = u;
        }
        return null;
      });
      _ch.invokeMethod<String>('getInitialLink').then((raw) {
        final u = parseUsername(raw ?? '');
        if (u != null && pending.value == null) pending.value = u;
      }, onError: (_) {});
    } catch (_) {}
  }

  static String? normalize(String raw) {
    var s = raw.trim();
    if (s.startsWith('@')) s = s.substring(1);
    s = s.toLowerCase();
    if (s.isEmpty || s.length > 64) return null;
    if (!RegExp(r'^[\p{L}\p{N}_.-]+$', unicode: true).hasMatch(s)) {
      return null;
    }
    return s;
  }

  static String? parseUsername(String raw) {
    try {
      final uri = Uri.parse(raw.trim());
      if (uri.scheme == 'sline') {
        return normalize(
            uri.queryParameters['u'] ?? uri.queryParameters['username'] ?? '');
      }
      if (uri.host == 'sline-chat.web.app' && uri.path.startsWith('/@')) {
        final pathPart = uri.path.substring(2);
        String decoded;
        try {
          decoded = Uri.decodeComponent(pathPart);
        } catch (_) {
          decoded = pathPart;
        }
        return normalize(decoded);
      }
    } catch (_) {}
    return null;
  }
}

/// Открывает публичный канал/группу по @username из deep link.
Future<void> openSlineUsernameLink(
  BuildContext context,
  User user,
  String rawUsername, {
  Profile? myProfile,
}) async {
  final uname = SLineDeepLinks.normalize(rawUsername);
  if (uname == null) return;

  void toast(String m) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  // Канал
  try {
    final cs = await FirebaseDatabase.instance.ref('channels').get();
    if (cs.exists && cs.value is Map) {
      for (final e in (cs.value as Map).entries) {
        if (e.value is! Map) continue;
        final d = Map<String, dynamic>.from(e.value as Map);
        final u1 = (d['username'] ?? '').toString().toLowerCase();
        final u2 = (d['slug'] ?? '').toString().toLowerCase();
        if (u1 != uname && u2 != uname) continue;
        final id = e.key.toString();
        if (!context.mounted) return;
        final adminId = (d['admin_id'] ?? d['owner_id'] ?? '').toString();
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ChannelScreen(
            user: user,
            channelId: id,
            chatKey: slEntityIndexKeyFor(id, d, true),
            channelName: (d['name'] ?? d['title'] ?? '@$uname').toString(),
            avatarUrl: (d['avatar_url'] ?? d['avatarUrl'])?.toString(),
            description: (d['description'] ?? '').toString(),
            isAdmin: adminId == user.uid,
            isPublic: d['public'] != false && d['is_public'] != false,
            slug: u2.isNotEmpty ? u2 : u1,
          ),
        ));
        return;
      }
    }
  } catch (_) {}

  // Группа
  try {
    final gs = await FirebaseDatabase.instance.ref('groups').get();
    if (gs.exists && gs.value is Map) {
      for (final e in (gs.value as Map).entries) {
        if (e.value is! Map) continue;
        final d = Map<String, dynamic>.from(e.value as Map);
        if ((d['type'] ?? '').toString().toLowerCase() == 'channel') continue;
        final u1 = (d['username'] ?? '').toString().toLowerCase();
        final u2 = (d['slug'] ?? '').toString().toLowerCase();
        if (u1 != uname && u2 != uname) continue;
        final id = e.key.toString();
        final chatKey = id.startsWith('g_') ? id : 'g_$id';
        bool member = false;
        try {
          final ms = await FirebaseDatabase.instance
              .ref('group_members/$id/${user.uid}')
              .get();
          member = ms.exists;
        } catch (_) {}
        if (!member) {
          final isPublic = d['public'] != false && d['is_public'] != false;
          if (!isPublic) {
            toast('Это закрытая группа. Нужна ссылка-приглашение.');
            return;
          }
          try {
            await FirebaseDatabase.instance
                .ref('group_members/$id/${user.uid}')
                .set({'role': 'member', 'muted': false});
            await FirebaseDatabase.instance
                .ref('user_chat_index/${user.uid}/$chatKey')
                .set(true);
          } catch (_) {
            toast(
                'Не удалось вступить в группу. Возможно, аккаунт ещё на проверке.');
            return;
          }
        }
        if (!context.mounted) return;
        final name = (d['name'] ?? d['title'] ?? '@$uname').toString();
        final avatar = (d['avatar_url'] ?? d['avatarUrl'])?.toString();
        final slug = u2.isNotEmpty ? u2 : u1;
        final peer = Profile(
          id: chatKey,
          firstName: name,
          username: slug,
          avatarUrl: avatar,
          color: '#6D5DF6',
          bio: (d['admin_id'] ?? d['owner_id'] ?? '').toString(),
        );
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ChatScreen(
            user: user,
            peer: peer,
            chatKey: chatKey,
            myProfile: myProfile,
          ),
        ));
        return;
      }
    }
  } catch (_) {}

  toast('Канал или группа @$uname не найдены');
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, s) {
        if (s.connectionState == ConnectionState.waiting) {
          return Scaffold(
              backgroundColor: themeCtrl.bg,
              body: const Center(child: CircularProgressIndicator()));
        }
        // После перезапуска: восстановить pending из RTDB
        if (s.hasData) {
          // Без подтверждений входа не ждём чтение флага из RTDB: иначе при
          // медленной сети или недоступном workers.dev вход «зависает»
          // на спиннере вместо перехода в чаты.
          if (SLineAuthLock.skipAuthConfirmations) {
            return ValueListenableBuilder<bool>(
              valueListenable: SLineAuthLock.holdLogin,
              builder: (_, hold, __) {
                if (hold) return const LoginScreen();
                return MainShell(user: s.data!);
              },
            );
          }
          return FutureBuilder<bool>(
            future: slIsAwaitingLoginCode(s.data!.uid),
            builder: (context, aw) {
              if (aw.connectionState == ConnectionState.waiting) {
                return Scaffold(
                    backgroundColor: themeCtrl.bg,
                    body: const Center(child: CircularProgressIndicator()));
              }
              final mustCode = !SLineAuthLock.skipAuthConfirmations &&
                  ((aw.data == true) || SLineAuthLock.pendingCode.value);
              if (mustCode) {
                SLineAuthLock.pendingCode.value = true;
                return SLineCodeGate(user: s.data!);
              }
              return ValueListenableBuilder<bool>(
                valueListenable: SLineAuthLock.pendingCode,
                builder: (_, pending, __) {
                  return ValueListenableBuilder<bool>(
                    valueListenable: SLineAuthLock.holdLogin,
                    builder: (_, hold, __) {
                      if (pending && !SLineAuthLock.skipAuthConfirmations) {
                        return SLineCodeGate(user: s.data!);
                      }
                      if (hold) return const LoginScreen();
                      return MainShell(user: s.data!);
                    },
                  );
                },
              );
            },
          );
        }
        return ValueListenableBuilder<bool>(
          valueListenable: SLineAuthLock.holdLogin,
          builder: (_, hold, __) {
            return const LoginScreen();
          },
        );
      },
    );
  }
}

/// Экран ввода кода из SLine / резервного после пароля
class SLineCodeGate extends StatefulWidget {
  final User user;
  const SLineCodeGate({super.key, required this.user});
  @override
  State<SLineCodeGate> createState() => _SLineCodeGateState();
}

class _SLineCodeGateState extends State<SLineCodeGate> {
  final codeC = TextEditingController();
  bool loading = false;
  String? error;
  String? sentCodeHint;
  bool codeSent = false;

  @override
  void initState() {
    super.initState();
    _sendCode();
  }

  @override
  void dispose() {
    codeC.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final uid = widget.user.uid;
      await ensureSLineSystemChat(uid);
      // Один код на 5 минут (как на вебе)
      String code;
      try {
        final prev = await FirebaseDatabase.instance
            .ref('sessions/$uid/last_login_code')
            .get();
        final pm = prev.value is Map
            ? Map<String, dynamic>.from(prev.value as Map)
            : null;
        final oldC = (pm?['code'] ?? '').toString();
        final oldTs = int.tryParse('${pm?['ts'] ?? 0}') ?? 0;
        if (oldC.length >= 4 &&
            DateTime.now().millisecondsSinceEpoch - oldTs < 5 * 60 * 1000) {
          code = oldC;
        } else {
          code = generateLoginCode();
          await FirebaseDatabase.instance
              .ref('sessions/$uid/last_login_code')
              .set({
            'code': code,
            'ts': DateTime.now().millisecondsSinceEpoch,
          });
        }
      } catch (_) {
        code = generateLoginCode();
      }
      try {
        await FirebaseDatabase.instance.ref('pending_login_codes/$uid/$code').set({
          'code': code,
          'created': DateTime.now().millisecondsSinceEpoch,
          'expires': DateTime.now()
              .add(const Duration(minutes: 10))
              .millisecondsSinceEpoch,
        });
      } catch (_) {}
      try {
        await FirebaseDatabase.instance.ref('device_link/$code').set({
          'uid': uid,
          'code': code,
          'created': DateTime.now().millisecondsSinceEpoch,
          'status': 'pending',
          'for_sline': true,
        });
      } catch (_) {}
      // Чат SLine
      try {
        await sendSLineSystemMessage(uid, formatSLineLoginCodeMessage(code));
      } catch (e) {
        try {
          await sendSLineSystemMessage(
            uid,
            'Код для входа в SLine: $code. Не давайте код никому.',
          );
        } catch (_) {}
      }
      // Email (основной или привязанный)
      String? emailHint;
      String? emailErr;
      try {
        final mail = await resolveUserRealEmail(widget.user);
        if (mail == null) {
          emailErr = 'no_email';
        } else {
          final err = await slSendLoginEmailCode(mail, code);
          if (err == null) {
            emailHint = mail;
          } else {
            emailErr = err;
            emailHint = null;
            // сохраняем, чтобы видеть в UI
            try {
              await FirebaseDatabase.instance
                  .ref('email_send_log/${widget.user.uid}')
                  .push()
                  .set({
                'to': mail,
                'error': err,
                'at': DateTime.now().millisecondsSinceEpoch,
              });
            } catch (_) {}
          }
        }
      } catch (e) {
        emailErr = '$e';
      }
      // Telegram @SLineCodesBot — синхронизируем код с тем, что реально в боте
      String? tgHint;
      String? tgErr;
      try {
        var terr = await slSendTelegramCodeViaWorker(code: code, uid: uid);
        if (terr != null && terr.startsWith('SYNC:')) {
          final synced = terr.substring(5);
          code = synced;
          try {
            await FirebaseDatabase.instance
                .ref('pending_login_codes/$uid/$code')
                .set({
              'code': code,
              'created': DateTime.now().millisecondsSinceEpoch,
              'expires': DateTime.now()
                  .add(const Duration(minutes: 10))
                  .millisecondsSinceEpoch,
            });
            await FirebaseDatabase.instance.ref('device_link/$code').set({
              'uid': uid,
              'code': code,
              'created': DateTime.now().millisecondsSinceEpoch,
              'status': 'pending',
              'for_sline': true,
            });
            await FirebaseDatabase.instance
                .ref('sessions/$uid/last_login_code')
                .set({
              'code': code,
              'ts': DateTime.now().millisecondsSinceEpoch,
            });
            await sendSLineSystemMessage(uid, formatSLineLoginCodeMessage(code));
          } catch (_) {}
          terr = null;
          tgHint = 'Telegram';
        } else if (terr == null) {
          tgHint = 'Telegram';
        } else if (terr == 'not_linked') {
          tgErr = 'not_linked';
        } else {
          tgErr = terr;
        }
      } catch (e) {
        tgErr = '$e';
      }
      // уведомление о попытке входа в чат
      try {
        final un = (await loadProfile(uid))?.username ?? 'user';
        await sendSLineSystemMessage(
          uid,
          formatSLineNewDeviceMessage(
            username: un,
            device: 'Android / SLine App',
            place: 'Неизвестно',
          ),
        );
      } catch (_) {}
      if (mounted) {
        setState(() {
          codeSent = true;
          final parts = <String>['Код в чате SLine'];
          if (emailHint != null) parts.add('email $emailHint');
          if (tgHint != null) parts.add('Telegram');
          if (emailErr == 'no_email') {
            /* skip */ }
          else if (emailErr != null) parts.add('email ошибка');
          if (tgErr == 'not_linked') {
            parts.add('TG: откройте t.me/SLineCodesBot?start=${widget.user.uid}');
          } else if (tgErr != null) {
            parts.add('TG ошибка');
          }
          sentCodeHint = parts.join(' · ');
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error =
              'Ошибка, код не отправился. Введите резервный код или второй пароль (PIN).';
          codeSent = true;
        });
      }
    }
  }

  Future<void> _verify() async {
    final enteredRaw = codeC.text.trim();
    final entered = enteredRaw.replaceAll(RegExp(r'\s+'), '');
    final digits = entered.replaceAll(RegExp(r'\D'), '');
    if (entered.isEmpty) {
      setState(() => error = 'Введите код');
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    final uid = widget.user.uid;
    var ok = false;
    try {
      final snap =
          await FirebaseDatabase.instance.ref('pending_login_codes/$uid').get();
      if (snap.exists && snap.value is Map) {
        final now = DateTime.now().millisecondsSinceEpoch;
        for (final e in (snap.value as Map).entries) {
          if (e.value is! Map) continue;
          final m = Map<String, dynamic>.from(e.value as Map);
          final codeVal = (m['code'] ?? e.key).toString().trim();
          final exp = int.tryParse('${m['expires'] ?? 0}') ?? 0;
          if (exp > 0 && exp < now) {
            try {
              await FirebaseDatabase.instance
                  .ref('pending_login_codes/$uid/${e.key}')
                  .remove();
            } catch (_) {}
            continue;
          }
          if (codeVal == entered || codeVal == digits) {
            ok = true;
            try {
              await FirebaseDatabase.instance
                  .ref('pending_login_codes/$uid/${e.key}')
                  .remove();
            } catch (_) {}
            break;
          }
        }
      }
      // device_link больше не читается: rules отдают его только владельцу,
      // а любой чужой код должен считаться неверным без исключения.
      // sessions last_login_code
      if (!ok) {
        try {
          final prev = await FirebaseDatabase.instance
              .ref('sessions/$uid/last_login_code')
              .get();
          if (prev.value is Map) {
            final c = (Map<String, dynamic>.from(prev.value as Map)['code'] ?? '')
                .toString();
            if (c == entered || c == digits) ok = true;
          }
        } catch (_) {}
      }
      // Worker KV (код из Telegram)
      if (!ok && digits.length >= 4) {
        try {
          final token = await widget.user.getIdToken();
          final res = await http
              .post(
                Uri.parse(
                    '${B2Storage.proxyUrl}/api/telegram/verify-code'),
                headers: {
                  'Content-Type': 'application/json',
                  if (token != null && token.isNotEmpty)
                    'Authorization': 'Bearer $token',
                },
                body: jsonEncode({'code': digits, 'uid': uid}),
              )
              .timeout(const Duration(seconds: 12));
          if (res.statusCode == 200) {
            final data = jsonDecode(res.body);
            if (data is Map && data['ok'] == true) ok = true;
          }
        } catch (_) {}
      }
      if (!ok) {
        ok = await consumeRecoveryCode(uid, entered.toUpperCase());
        if (!ok) ok = await consumeRecoveryCode(uid, entered);
      }
      // Второй пароль (PIN)
      if (!ok) {
        ok = await verifySecondPin(uid, entered);
        if (!ok && digits.isNotEmpty) {
          ok = await verifySecondPin(uid, digits);
        }
      }
    } catch (_) {}
    if (!ok) {
      if (mounted) {
        setState(() {
          loading = false;
          error =
              'Неверный код. Подойдут: код SLine, Telegram, второй PIN или ключ восстановления';
        });
      }
      return;
    }
    // успех — сообщение о входе ОБЯЗАТЕЛЬНО в чат SLine (и на этом телефоне тоже)
    try {
      await ensureSLineSystemChat(uid);
      final un = (await loadProfile(uid))?.username ?? 'user';
      final device = 'Android / SLine App';
      final place = 'Неизвестно';
      final text = formatSLineNewDeviceMessage(
        username: un,
        device: device,
        place: place,
      );
      // Пишем напрямую несколько раз / путей, чтобы точно появилось
      await sendSLineSystemMessage(uid, text);
      try { await slNotifyTelegramLogin(device: device, place: place); } catch (_) {}
      // Баннер «Это были Вы?» не показываем — вход уже подтверждён кодом/PIN
      try {
        await slTouchUserSession(uid, announceLogin: false);
      } catch (_) {}
      // Снимаем висящие security_alerts (если были)
      try {
        final alerts = await FirebaseDatabase.instance.ref('security_alerts/$uid').get();
        if (alerts.exists && alerts.value is Map) {
          final map = Map<String, dynamic>.from(alerts.value as Map);
          for (final e in map.entries) {
            if (e.value is Map && (e.value as Map)['status'] == 'pending') {
              await FirebaseDatabase.instance
                  .ref('security_alerts/$uid/${e.key}')
                  .update({
                'status': 'confirmed',
                'resolved_at': DateTime.now().millisecondsSinceEpoch,
              });
            }
          }
        }
      } catch (_) {}
    } catch (_) {
      try {
        await sendSLineSystemMessage(
          uid,
          'Вход с нового устройства. Android / SLine App. Если это были не Вы — завершите сеанс в Настройках → Сеансы.',
        );
      } catch (_) {}
    }
    await slSetAwaitingLoginCode(widget.user.uid, false);
  }

  Future<void> _cancel() async {
    try {
      await slSetAwaitingLoginCode(widget.user.uid, false);
    } catch (_) {
      SLineAuthLock.pendingCode.value = false;
    }
    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final dark = !themeCtrl.light;
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 24),
              const Icon(Icons.shield_outlined, size: 48, color: Color(0xFF4C7CF3)),
              const SizedBox(height: 16),
              Text(
                'Подтверждение входа',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: themeCtrl.text,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                sentCodeHint ??
                    'Введите один из вариантов:\n• код из чата SLine\n• код из Telegram (@SLineCodesBot)\n• второй пароль (PIN)\n• ключ / резервный код',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: themeCtrl.muted,
                ),
              ),
              const SizedBox(height: 28),
              TextField(
                controller: codeC,
                keyboardType: TextInputType.text,
                textAlign: TextAlign.center,
                textCapitalization: TextCapitalization.characters,
                maxLength: 12,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 3,
                ),
                decoration: InputDecoration(
                  labelText: 'SLine / Telegram / PIN / ключ',
                  hintText: 'код из SLine, TG, PIN или recovery',
                  counterText: '',
                  filled: true,
                  fillColor: dark ? const Color(0xFF151C27) : const Color(0xFFF0F2F5),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onSubmitted: (_) => _verify(),
              ),
              if (error != null) ...[
                const SizedBox(height: 10),
                Text(error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Color(0xFFFF5C7A))),
              ],
              const SizedBox(height: 12),
              TextButton(
                onPressed: loading
                    ? null
                    : () async {
                        final pin = await Navigator.of(context).push<String>(
                          MaterialPageRoute(
                            builder: (_) => const SLinePinPadPage(
                              title: 'Второй пароль',
                              subtitle: 'Введите PIN вместо кода',
                            ),
                          ),
                        );
                        if (pin != null && pin.isNotEmpty) {
                          codeC.text = pin;
                          await _verify();
                        }
                      },
                child: const Text('Ввести второй пароль (PIN)'),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: loading ? null : _verify,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: loading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Подтвердить'),
              ),
              const SizedBox(height: 10),
              TextButton(
                onPressed: loading
                    ? null
                    : () async {
                        final link = slineTelegramBotLink(widget.user.uid);
                        try {
                          await launchUrl(Uri.parse(link),
                              mode: LaunchMode.externalApplication);
                        } catch (_) {}
                      },
                child: const Text('Открыть бота Telegram'),
              ),
              TextButton(
                onPressed: loading ? null : _sendCode,
                child: const Text('Отправить код ещё раз'),
              ),
              TextButton(
                onPressed: loading ? null : _cancel,
                child: const Text('Отмена'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── models ──────────────────────────────────────────────────
class Profile {
  final String id;
  final String firstName;
  final String lastName;
  final String username;
  final String? email;
  final String color;
  final String? avatarUrl;
  final String? bio;
  final bool isSaved;
  final bool isBot;
  final bool isVerified;
  Profile({
    required this.id,
    required this.firstName,
    this.lastName = '',
    required this.username,
    this.email,
    this.color = '#4C7CF3',
    this.avatarUrl,
    this.bio,
    this.isSaved = false,
    this.isBot = false,
    this.isVerified = false,
  });
  String get displayName {
    if (isSaved) return 'Избранное';
    final n = '$firstName $lastName'.trim();
    return n.isEmpty ? (username.isNotEmpty ? username : 'User') : n;
  }

  Color get colorValue {
    try {
      return Color(int.parse('FF${color.replaceAll('#', '')}', radix: 16));
    } catch (_) {
      return SLineColors.accentA;
    }
  }

  factory Profile.fromMap(String id, Map data) {
    String? av = (data['avatar_url'] ??
            data['avatar'] ??
            data['photo'] ??
            data['photo_url'] ??
            data['image'])
        ?.toString()
        .trim();
    if (av == null || av.isEmpty || av == 'null') {
      av = null;
    } else if (av.startsWith('//')) {
      av = 'https:$av';
    }
    final isBot = data['is_bot'] == true ||
        data['is_bot'] == 1 ||
        (data['type']?.toString() == 'bot');
    return Profile(
      id: id,
      firstName: (data['first_name'] ?? data['name'] ?? '').toString(),
      lastName: (data['last_name'] ?? '').toString(),
      username: (data['username'] ?? '').toString().toLowerCase(),
      email: data['email']?.toString(),
      color: (data['color'] ?? '#4C7CF3').toString(),
      avatarUrl: av,
      bio: data['bio']?.toString(),
      isBot: isBot,
      isVerified: data['verified'] == true ||
          data['verified'] == 1 ||
          data['verified'].toString() == 'true',
    );
  }

  static Profile saved(String uid) => Profile(
      id: uid,
      firstName: 'Избранное',
      username: 'saved',
      color: '#F5A623',
      isSaved: true);
}

class ChatPreview {
  final String chatKey;
  final String peerId;
  final Profile? peer;
  final String lastMessage;
  final int lastAt;
  final bool isSaved;
  final bool pinned;
  final bool archived;
  final String kind; // dm | group | channel | saved
  final int unread;
  ChatPreview({
    required this.chatKey,
    required this.peerId,
    this.peer,
    this.lastMessage = '',
    this.lastAt = 0,
    this.isSaved = false,
    this.pinned = false,
    this.archived = false,
    this.kind = 'dm',
    this.unread = 0,
  });

  ChatPreview copyWith({
    String? peerId,
    Profile? peer,
    String? lastMessage,
    int? lastAt,
    bool? isSaved,
    bool? pinned,
    bool? archived,
    String? kind,
    int? unread,
  }) {
    return ChatPreview(
      chatKey: chatKey,
      peerId: peerId ?? this.peerId,
      peer: peer ?? this.peer,
      lastMessage: lastMessage ?? this.lastMessage,
      lastAt: lastAt ?? this.lastAt,
      isSaved: isSaved ?? this.isSaved,
      pinned: pinned ?? this.pinned,
      archived: archived ?? this.archived,
      kind: kind ?? this.kind,
      unread: unread ?? this.unread,
    );
  }
}

/// Tenor + Giphy fallback для GIF
class TenorGif {
  static const apiKey = 'AIzaSyAyimkuZywAyKCF0GDVzwRJD9GtqJL2QfA';
  static const clientKey = 'sline_flutter';
  static const base = 'https://tenor.googleapis.com/v2';
  // публичный beta-ключ Giphy (часто работает без регистрации)
  static const giphyKey = 'sxpRBM6XW27ZSGPJzxSmbjU9Yd8L9G0Q';

  static Future<List<String>> search(String q, {int limit = 24}) async {
    final fromTenor = await _tenor(q, limit: limit);
    if (fromTenor.isNotEmpty) return fromTenor;
    return _giphy(q, limit: limit);
  }

  static Future<List<String>> _tenor(String q, {int limit = 24}) async {
    final path = q.trim().isEmpty ? 'featured' : 'search';
    final uri = Uri.parse('$base/$path').replace(queryParameters: {
      'key': apiKey,
      'client_key': clientKey,
      'limit': '$limit',
      'media_filter': 'gif,tinygif,mediumgif,nanogif',
      'contentfilter': 'medium',
      if (q.trim().isNotEmpty) 'q': q.trim(),
    });
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return [];
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final results = (j['results'] as List?) ?? [];
      final urls = <String>[];
      for (final item in results) {
        if (item is! Map) continue;
        final m = item['media_formats'];
        if (m is! Map) continue;
        String? best;
        for (final k in ['gif', 'mediumgif', 'tinygif', 'nanogif']) {
          final f = m[k];
          if (f is Map && f['url'] is String) {
            best = f['url'] as String;
            if (k == 'gif' || k == 'mediumgif') break;
          }
        }
        if (best != null) urls.add(best);
      }
      return urls;
    } catch (_) {
      return [];
    }
  }

  static Future<List<String>> _giphy(String q, {int limit = 24}) async {
    try {
      final path = q.trim().isEmpty ? 'trending' : 'search';
      final uri = Uri.parse('https://api.giphy.com/v1/gifs/$path').replace(
        queryParameters: {
          'api_key': giphyKey,
          'limit': '$limit',
          'rating': 'pg-13',
          if (q.trim().isNotEmpty) 'q': q.trim(),
        },
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return [];
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final data = (j['data'] as List?) ?? [];
      final urls = <String>[];
      for (final item in data) {
        if (item is! Map) continue;
        final images = item['images'];
        if (images is! Map) continue;
        final fixed = images['fixed_height'] ?? images['original'] ?? images['downsized'];
        if (fixed is Map && fixed['url'] is String) {
          urls.add(fixed['url'] as String);
        }
      }
      return urls;
    } catch (_) {
      return [];
    }
  }
}


/// Убираем хвост взлома вида " — @USERNAME" / "\n— @xxx" в конце текста
String sanitizeChatText(String s) {
  if (s.isEmpty) return s;
  var out = s;
  // многострочный хвост "— @name" / "- @name" в конце любой строки
  out = out.replaceAll(
      RegExp(r'[ \t]*[—\-]\s*@[A-Za-z0-9_]+\s*$', multiLine: true), '');
  // если весь хвост был на отдельной строке
  out = out.replaceAll(RegExp(r'\n[ \t]*$'), '');
  return out.trimRight();
}


/// Нормализация URL медиа с веба (percent-encoding, media_url, data URI)
String normalizeMediaUrl(String raw) {
  var u = raw.trim();
  if (u.isEmpty) return u;
  // Протокол-относительные ссылки с веба: //host/path → https://host/path
  if (u.startsWith('//')) u = 'https:$u';
  // Не даём подсунуть javascript:/data:text/html и т.п.
  // http(s), data-медиа, blob и локальные файлы (file://, /path, content://)
  // нужны для показа уже отправленных и ещё загружаемых медиа.
  final low = u.toLowerCase();
  final safe = low.startsWith('http://') ||
      low.startsWith('https://') ||
      low.startsWith('data:image/') ||
      low.startsWith('data:audio/') ||
      low.startsWith('data:video/') ||
      low.startsWith('blob:') ||
      low.startsWith('file://') ||
      low.startsWith('content://') ||
      u.startsWith('/');
  if (!safe) return '';
  // Повторное декодирование %XX (веб иногда двойно кодирует)
  for (var i = 0; i < 2; i++) {
    try {
      if (u.contains('%')) {
        final d = Uri.decodeFull(u);
        if (d.isNotEmpty) u = d;
      }
    } catch (_) {
      try {
        final d = Uri.decodeComponent(u);
        if (d.isNotEmpty) u = d;
      } catch (_) {}
    }
  }
  // data:image/svg+xml;charset=utf-8,<svg...  /  base64
  if (u.startsWith('data:image')) {
    return u;
  }
  // Обрезанные/кривые схемы
  if (u.startsWith('//')) u = 'https:$u';
  return u;
}

class ChatMessage {
  final String id;
  final String senderId;
  final String? receiverId;
  final String content;
  final String type;
  final String? fileUrl;
  final int createdAt;
  final String? replyToId;
  final String? replyPreview;
  final bool pinned;
  final bool fromSline;
  /// emoji → list of user ids (как на вебе)
  final Map<String, List<String>> reactions;
  /// Канонические данные подарка (web/mobile), null для остальных сообщений
  final GiftInfo? gift;
  ChatMessage({
    required this.id,
    required this.senderId,
    this.receiverId,
    required this.content,
    this.type = 'text',
    this.fileUrl,
    required this.createdAt,
    this.replyToId,
    this.replyPreview,
    this.pinned = false,
    this.fromSline = false,
    this.reactions = const {},
    this.gift,
  });

  static const reactionEmojis = ['❤️', '😂', '👍', '😮', '😢', '🔥'];

  factory ChatMessage.fromMap(String id, Map data) {
    int at = 0;
    final raw = data['created_at'] ?? data['created_at_ms'];
    if (raw is int) {
      at = raw > 1000000000000 ? raw : raw * 1000;
    } else if (raw != null) {
      final p = int.tryParse(raw.toString());
      if (p != null) {
        at = p > 1000000000000 ? p : p * 1000;
      } else {
        at = DateTime.tryParse(raw.toString())?.millisecondsSinceEpoch ?? 0;
      }
    }
    // web reply format: content starts with ↪ #id|preview\n
    // text (web) приоритетнее content (старый мобильный), но старые мобильные
    // сообщения хранят только content — поддерживаем оба варианта.
    String content =
        (data['text'] ?? data['content'] ?? '').toString();
    content = sanitizeChatText(content);
    String? replyId;
    String? replyPrev;
    final m = RegExp(r'^↪ #([^|]+)\|([^\n]*)\n([\s\S]*)$').firstMatch(content);
    if (m != null) {
      replyId = m.group(1)?.trim();
      replyPrev = m.group(2);
      content = m.group(3) ?? '';
    }
    // Веб и новые клиенты хранят ответ в отдельных полях reply_to / reply_text
    if (replyId == null || replyId.isEmpty) {
      final r = data['reply_to'] ?? data['replyTo'] ?? data['reply_to_msg_id'];
      final rs = r?.toString().trim() ?? '';
      if (rs.isNotEmpty) replyId = rs;
    }
    if (replyPrev == null || replyPrev.isEmpty) {
      final rt = data['reply_text'] ?? data['replyText'];
      if (rt != null) {
        final rts = rt.toString();
        if (rts.isNotEmpty) replyPrev = rts;
      }
    }
    if (replyId == null || replyId.isEmpty) {
      replyId = null;
    } else if (replyPrev == null || replyPrev.isEmpty) {
      replyPrev = 'Сообщение';
    }
    var type = (data['type'] ?? 'text').toString();
    var fileUrl = (data['file_url'] ??
            data['url'] ??
            data['media_url'] ??
            data['image_url'] ??
            data['photo_url'])
        ?.toString();
    if (fileUrl != null) fileUrl = normalizeMediaUrl(fileUrl);
    // Подарок с веба/приложения: канонический текст emoji|title|cost|0/1|id|instance,
    // поля gift_* или старые мобильные gift_emoji/gift_name/gift_price.
    final rawType = type;
    final gift = giftInfoFromMessageFields(
      Map<String, dynamic>.from(data),
      content,
    );
    var isGift = rawType == 'gift' || rawType == 'scoin_transfer';
    if (!isGift && gift != null) {
      final hasGiftFields = data['gift_id'] != null ||
          data['gift_emoji'] != null ||
          data['gift_name'] != null ||
          data['gift_price'] != null ||
          data['gift_instance'] != null;
      if (hasGiftFields || (rawType == 'text' && parseGiftText(content) != null)) {
        isGift = true;
      }
    }
    GiftInfo? giftOut;
    if (isGift) {
      giftOut = gift ??
          GiftInfo(
            giftId: 'legacy',
            emoji: '🎁',
            title: 'Подарок',
            cost: 0,
            collectible: false,
            instanceId: '',
            fromId: (data['sender_id'] ?? '').toString(),
          );
      if (rawType != 'scoin_transfer') type = 'gift';
      if (fileUrl == null || fileUrl.isEmpty) {
        fileUrl = giftOut.giftId;
      }
    }
    // Аудио-файл не путать с voice, если type=file
    if (type == 'file' && fileUrl != null) {
      final low = '${fileUrl.toLowerCase()} ${content.toLowerCase()}';
      if (low.contains('.mp3') ||
          low.contains('.m4a') ||
          low.contains('.ogg') ||
          low.contains('.opus') ||
          low.contains('.wav')) {
        // остаётся file — UI откроет плеер
      }
    }
    // Иногда веб кладёт ссылку только в content
    if ((fileUrl == null || fileUrl.isEmpty) &&
        (type == 'image' ||
            type == 'gif' ||
            type == 'sticker' ||
            type == 'video' ||
            type == 'photo')) {
      final c = content.trim();
      if (c.startsWith('http') || c.startsWith('data:image')) {
        fileUrl = normalizeMediaUrl(c);
      }
    }
    // веб: gif часто type=image/gif или url содержит tenor/giphy
    if (type == 'image' &&
        fileUrl != null &&
        (fileUrl.contains('.gif') ||
            fileUrl.contains('tenor.com') ||
            fileUrl.contains('giphy.com'))) {
      type = 'gif';
    }
    final reactions = <String, List<String>>{};
    final rawR = data['reactions'];
    if (rawR is Map) {
      rawR.forEach((k, v) {
        if (v is List) {
          reactions[k.toString()] =
              v.map((e) => e.toString()).toList();
        } else if (v is Map) {
          // {uid: true}
          reactions[k.toString()] =
              v.keys.map((e) => e.toString()).toList();
        }
      });
    }
    final sid = (data['sender_id'] ?? data['senderId'] ?? '').toString();
    final fromSline = data['from_sline'] == true ||
        data['system_notice'] == true ||
        sid == kSLineSystemUid;
    return ChatMessage(
      id: id,
      senderId: sid,
      receiverId: data['receiver_id']?.toString(),
      content: content,
      type: type,
      fileUrl: fileUrl,
      createdAt: at,
      replyToId: replyId,
      replyPreview: replyPrev,
      pinned: data['pinned'] == true,
      fromSline: fromSline,
      reactions: reactions,
      gift: giftOut,
    );
  }

  String get timeLabel {
    if (createdAt <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(createdAt);
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}

/// Подарок 1:1 как на веб-версии SLine (id, emoji, название, цена, коллекционный)
class GiftDef {
  final String id;
  final String emoji;
  final String title;
  final int cost;
  final bool collectible;
  const GiftDef(this.id, this.emoji, this.title, this.cost,
      {this.collectible = false});
  int get refund => cost > 0 ? (cost ~/ 2).clamp(1, 1 << 30) : 1;
}

/// Канонические данные подарка в сообщении или инвентаре
class GiftInfo {
  final String giftId;
  final String emoji;
  final String title;
  final int cost;
  final bool collectible;
  final String instanceId;
  final String fromId;
  const GiftInfo({
    required this.giftId,
    required this.emoji,
    required this.title,
    required this.cost,
    required this.collectible,
    this.instanceId = '',
    this.fromId = '',
  });
  int get refund => cost > 0 ? (cost ~/ 2).clamp(1, 1 << 30) : 1;
}

class SLineGifts {
  static const List<GiftDef> items = <GiftDef>[
    GiftDef('rose', '🌹', 'Роза', 15),
    GiftDef('coffee', '☕', 'Кофе', 20),
    GiftDef('bear', '🧸', 'Мишка', 20),
    GiftDef('cake', '🎂', 'Торт', 25),
    GiftDef('heart', '💝', 'Сердце', 35),
    GiftDef('rocket', '🚀', 'Ракета', 40),
    GiftDef('star', '⭐', 'Звезда', 50),
    GiftDef('diamond', '💎', 'Алмаз', 60),
    GiftDef('crown', '👑', 'Корона', 80),
    GiftDef('unicorn', '🦄', 'Единорог', 100),
    GiftDef('gold_rose', '🥀', 'Золотая роза', 400, collectible: true),
    GiftDef('trophy', '🏆', 'Кубок', 800, collectible: true),
    GiftDef('crystal', '💠', 'Кристалл', 1500, collectible: true),
    GiftDef('dragon', '🐉', 'Дракон', 5000, collectible: true),
    GiftDef('phoenix', '🔥', 'Феникс', 12000, collectible: true),
    GiftDef('legend', '✨', 'Легенда', 25000, collectible: true),
    GiftDef('galaxy', '🌀', 'Галактика', 50000, collectible: true),
    GiftDef('mythic', '🌌', 'Мифик', 100000, collectible: true),
  ];

  static List<GiftDef> get regular =>
      items.where((g) => !g.collectible).toList(growable: false);

  static List<GiftDef> get collectible =>
      items.where((g) => g.collectible).toList(growable: false);

  static GiftDef? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    final clean = id.startsWith('gift:') ? id.substring(5) : id;
    for (final g in items) {
      if (g.id == clean) return g;
    }
    return null;
  }

  static String emojiFor(String? id) => byId(id)?.emoji ?? '🎁';

  static String labelFor(String? id) => byId(id)?.title ?? 'Подарок';

  static int priceFor(String? id) => byId(id)?.cost ?? 0;

  static int sellFor(String? id) => byId(id)?.refund ?? 1;
}

int _giftInt(dynamic v, [int fallback = 0]) {
  if (v is num) return v.toInt();
  if (v == null) return fallback;
  return int.tryParse(v.toString()) ?? fallback;
}

bool _giftBool(dynamic v) =>
    v == true || v == 1 || v?.toString().toLowerCase() == 'true' || v?.toString() == '1';

String encodeGiftText(GiftDef def, String instanceId) =>
    '${def.emoji}|${def.title}|${def.cost}|${def.collectible ? '1' : '0'}|${def.id}|$instanceId';

/// Строгий разбор канонического текста подарка: emoji|title|cost|0/1|giftId|instanceId
GiftInfo? parseGiftText(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final parts = text.split('|');
  if (parts.length >= 6) {
    final cost = int.tryParse(parts[2].trim());
    final flag = parts[3].trim();
    final gid = parts[4].trim();
    if (cost != null &&
        cost >= 0 &&
        (flag == '0' || flag == '1') &&
        gid.isNotEmpty) {
      final def = SLineGifts.byId(gid);
      final instance = parts.sublist(5).join('|').trim();
      return GiftInfo(
        giftId: def?.id ?? gid,
        emoji: def?.emoji ?? (parts[0].trim().isNotEmpty ? parts[0].trim() : '🎁'),
        title: def?.title ?? (parts[1].trim().isNotEmpty ? parts[1].trim() : 'Подарок'),
        cost: def?.cost ?? cost,
        collectible: def?.collectible ?? (flag == '1'),
        instanceId: instance,
      );
    }
  }
  // старый формат: только эмодзи подарка
  for (final def in SLineGifts.items) {
    if (def.emoji == text) {
      return GiftInfo(
        giftId: def.id,
        emoji: def.emoji,
        title: def.title,
        cost: def.cost,
        collectible: def.collectible,
        instanceId: 'legacy',
      );
    }
  }
  final hasWord = RegExp(r'[A-Za-zА-Яа-яЁё0-9]').hasMatch(text);
  final hasEmoji = text.runes.any((r) => r > 0x2000);
  if (text.length <= 4 && !hasWord && hasEmoji) {
    return const GiftInfo(
      giftId: 'legacy',
      emoji: '🎁',
      title: 'Подарок',
      cost: 0,
      collectible: false,
      instanceId: 'legacy',
    );
  }
  return null;
}

/// Разбор записи инвентаря user_gifts (канонической веб-формат или старой мобильной)
GiftInfo giftInfoFromInventoryRecord(String instanceId, Map data) {
  final gid = (data['gift_id'] ?? '').toString().trim();
  final def = SLineGifts.byId(gid);
  final storedEmoji = (data['emoji'] ?? data['gift_emoji'] ?? '').toString().trim();
  final storedTitle = (data['title'] ?? data['gift_name'] ?? '').toString().trim();
  final rawCost = _giftInt(data['cost'], 0);
  final legacyPrice = _giftInt(data['gift_price'], 0);
  final storedCost = rawCost > 0 ? rawCost : legacyPrice;
  final collectible = def?.collectible ??
      (_giftBool(data['collectible']) || _giftBool(data['gift_collectible']));
  return GiftInfo(
    giftId: def?.id ?? (gid.isNotEmpty ? gid : 'legacy'),
    emoji: def?.emoji ?? (storedEmoji.isNotEmpty ? storedEmoji : '🎁'),
    title: def?.title ?? (storedTitle.isNotEmpty ? storedTitle : 'Подарок'),
    cost: def?.cost ?? (storedCost > 0 ? storedCost : 0),
    collectible: collectible,
    instanceId: instanceId,
    fromId: (data['from_id'] ?? data['fromId'] ?? '').toString(),
  );
}

/// Поля подарка из сообщения (веб: gift_*, старый мобильный: gift_emoji/gift_name/gift_price)
GiftInfo? giftInfoFromMessageFields(Map data, String rawText) {
  final type = (data['type'] ?? '').toString();
  final parsed = parseGiftText(rawText);
  final hasGiftField = data['gift_id'] != null ||
      data['gift_emoji'] != null ||
      data['gift_name'] != null ||
      data['gift_price'] != null;
  final trimmed = rawText.trimLeft();
  final isGift = type == 'gift' ||
      hasGiftField ||
      parsed != null ||
      trimmed.startsWith('gift:');
  if (!isGift) return null;
  final gidRaw = (data['gift_id'] ?? '').toString().trim();
  final gid = gidRaw.isNotEmpty ? gidRaw : (parsed?.giftId ?? '');
  final def = SLineGifts.byId(gid);
  final storedEmoji = (data['gift_emoji'] ?? data['emoji'] ?? '').toString().trim();
  final storedTitle =
      (data['gift_title'] ?? data['gift_name'] ?? data['title'] ?? '').toString().trim();
  final rawCost = _giftInt(data['gift_cost'], 0);
  final legacyPrice = _giftInt(data['gift_price'], 0);
  final storedCost = rawCost > 0 ? rawCost : legacyPrice;
  final storedColl = _giftBool(data['gift_collectible']) || _giftBool(data['collectible']);
  final instance = (data['gift_instance'] ?? data['giftInstance'] ?? parsed?.instanceId ?? '')
      .toString()
      .trim();
  return GiftInfo(
    giftId: def?.id ?? (gid.isNotEmpty ? gid : (parsed?.giftId ?? 'legacy')),
    emoji: def?.emoji ?? (storedEmoji.isNotEmpty ? storedEmoji : (parsed?.emoji ?? '🎁')),
    title: def?.title ?? (storedTitle.isNotEmpty ? storedTitle : (parsed?.title ?? 'Подарок')),
    cost: def?.cost ?? (storedCost > 0 ? storedCost : (parsed?.cost ?? 0)),
    collectible: def?.collectible ?? (storedColl || parsed?.collectible == true),
    instanceId: instance,
    fromId: (data['sender_id'] ?? data['senderId'] ?? '').toString(),
  );
}

/// SCoin / SLCoin — единый кошелёк профиля.
/// Каноническое поле slcoin (как в вебе), резервное scoin (старые мобильные аккаунты).
/// При любом изменении оба поля синхронизируются, чтобы веб и приложение видели один баланс.
class SCoin {
  static const int _maxBalance = 1000000000;

  static int _fieldTimestamp(Map m, String key) {
    final v = m[key];
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  static int? _field(Map m, String key) {
    final v = m[key];
    if (v == null) return null;
    final n = v is num ? v.toInt() : int.tryParse(v.toString());
    return n?.clamp(0, _maxBalance);
  }

  /// Единый баланс: канонические slcoin/scoin. Если оба поля различаются
  /// (старые аккаунты: веб писал slcoin, приложение — scoin), побеждает
  /// поле с более свежим timestamp. При равенстве — slcoin.
  static int _fromMap(Map? m) {
    if (m == null) return 0;
    final sl = _field(m, 'slcoin');
    final sc = _field(m, 'scoin');
    if (sl != null && sc != null) {
      if (sl == sc) return sl;
      final slTs = _fieldTimestamp(m, 'slcoin_updated');
      final scTs = _fieldTimestamp(m, 'scoin_updated');
      if (scTs > slTs) return sc;
      return sl;
    }
    return sl ?? sc ?? 0;
  }

  static Future<int> balance(String uid) async {
    try {
      final snap = await FirebaseDatabase.instance
          .ref('tables/profiles/$uid')
          .get();
      if (!snap.exists || snap.value is! Map) return 0;
      return _fromMap(Map<dynamic, dynamic>.from(snap.value as Map));
    } catch (_) {
      return 0;
    }
  }

  static Future<void> setBalance(String uid, int n) async {
    n = n.clamp(0, _maxBalance);
    final ref = FirebaseDatabase.instance.ref('tables/profiles/$uid');
    try {
      final probe = await ref.get();
      if (!probe.exists || probe.value is! Map) return;
      final probeMap = Map<dynamic, dynamic>.from(probe.value as Map);
      await ref.runTransaction((raw) {
        // Первый вызов транзакции RTDB приходит с raw == null, даже если узел
        // существует (локальный кэш пуст). Возвращаем значение из probe —
        // сервер сверит хэш и повторит вызов с реальными данными.
        if (raw != null && raw is! Map) return Transaction.abort();
        final out = raw is Map
            ? Map<Object?, Object?>.from(raw)
            : Map<Object?, Object?>.from(probeMap);
        final now = DateTime.now().millisecondsSinceEpoch;
        out['slcoin'] = n;
        out['scoin'] = n;
        out['scoin_updated'] = now;
        out['slcoin_updated'] = now;
        return Transaction.success(out);
      }, applyLocally: false);
    } catch (_) {}
  }

  /// Атомарно меняет баланс (delta < 0 — списание). Возвращает новый баланс или -1.
  static Future<int> change(String uid, int delta,
      {bool requireFunds = false}) async {
    if (delta == 0) return balance(uid);
    final ref = FirebaseDatabase.instance.ref('tables/profiles/$uid');
    Map<dynamic, dynamic>? probeMap;
    try {
      final probe = await ref.get();
      if (!probe.exists || probe.value is! Map) return -1;
      probeMap = Map<dynamic, dynamic>.from(probe.value as Map);
    } catch (_) {
      return -1;
    }
    try {
      final tx = await ref.runTransaction((raw) {
        // null на первом вызове — нормальное поведение RTDB-транзакции
        // (локальный кэш ещё пуст). Считаем от probe, сервер повторит с
        // актуальным значением и закоммитит результат.
        if (raw != null && raw is! Map) return Transaction.abort();
        final base = raw is Map
            ? Map<Object?, Object?>.from(raw)
            : Map<Object?, Object?>.from(probeMap!);
        final cur = _fromMap(base);
        if (requireFunds && cur + delta < 0) {
          return Transaction.abort();
        }
        final next = (cur + delta).clamp(0, _maxBalance);
        final now = DateTime.now().millisecondsSinceEpoch;
        base['slcoin'] = next;
        base['scoin'] = next;
        base['scoin_updated'] = now;
        base['slcoin_updated'] = now;
        return Transaction.success(base);
      }, applyLocally: false);
      if (!tx.committed) return -1;
      final v = tx.snapshot.value;
      if (v is Map) return _fromMap(Map<dynamic, dynamic>.from(v));
      return await balance(uid);
    } catch (_) {
      return -1;
    }
  }

  /// Ключи RTDB не допускают . # $ [ ] / — нормализуем ключ идемпотентности.
  static String _safeClaimKey(String key) =>
      key.replaceAll(RegExp(r'[.#$\[\]/]'), '_');

  /// Атомарное начисление с маркером идемпотентности (wallet_claims).
  /// >= 0 — новый баланс; -2 — уже начислялось; -1 — ошибка.
  static Future<int> claimCredit(String uid, int amount, String claimKey) async {
    if (amount <= 0 || claimKey.isEmpty) return -1;
    claimKey = _safeClaimKey(claimKey);
    final ref = FirebaseDatabase.instance.ref('tables/profiles/$uid');
    Map<dynamic, dynamic>? probeMap;
    try {
      final probe = await ref.get();
      if (!probe.exists || probe.value is! Map) return -1;
      probeMap = Map<dynamic, dynamic>.from(probe.value as Map);
    } catch (_) {
      return -1;
    }
    try {
      final tx = await ref.runTransaction((raw) {
        if (raw != null && raw is! Map) return Transaction.abort();
        final m = raw is Map
            ? Map<Object?, Object?>.from(raw)
            : Map<Object?, Object?>.from(probeMap!);
        final claimsRaw = m['wallet_claims'];
        final claims = claimsRaw is Map
            ? Map<Object?, Object?>.from(claimsRaw)
            : <Object?, Object?>{};
        if (_giftBool(claims[claimKey])) return Transaction.abort();
        final cur = _fromMap(m);
        final next = (cur + amount).clamp(0, _maxBalance);
        final now = DateTime.now().millisecondsSinceEpoch;
        m['slcoin'] = next;
        m['scoin'] = next;
        m['scoin_updated'] = now;
        m['slcoin_updated'] = now;
        claims[claimKey] = true;
        m['wallet_claims'] = claims;
        return Transaction.success(m);
      }, applyLocally: false);
      if (!tx.committed) {
        return await isClaimed(uid, claimKey) ? -2 : -1;
      }
      final v = tx.snapshot.value;
      if (v is Map) return _fromMap(Map<dynamic, dynamic>.from(v));
      return await balance(uid);
    } catch (_) {
      return await isClaimed(uid, claimKey) ? -2 : -1;
    }
  }

  static Future<bool> isClaimed(String uid, String claimKey) async {
    try {
      final snap = await FirebaseDatabase.instance
          .ref('tables/profiles/$uid/wallet_claims/${_safeClaimKey(claimKey)}')
          .get();
      return snap.exists && _giftBool(snap.value);
    } catch (_) {
      return false;
    }
  }

  /// Первый вход — 10 SCoin (один раз). Возвращает актуальный баланс.
  static Future<int> ensureStarter(String uid) async {
    final ref = FirebaseDatabase.instance.ref('tables/profiles/$uid');
    try {
      final probe = await ref.get();
      if (!probe.exists || probe.value is! Map) {
        return await balance(uid);
      }
      final cur = Map<dynamic, dynamic>.from(probe.value as Map);
      if (_giftBool(cur['scoin_granted'])) return _fromMap(cur);
      final hasWallet = cur.containsKey('slcoin') || cur.containsKey('scoin');
      if (hasWallet && _fromMap(cur) > 0) return _fromMap(cur);
      final tx = await ref.runTransaction((raw) {
        if (raw != null && raw is! Map) return Transaction.abort();
        final m = raw is Map
            ? Map<dynamic, dynamic>.from(raw)
            : Map<dynamic, dynamic>.from(cur);
        if (_giftBool(m['scoin_granted'])) return Transaction.abort();
        final has = m.containsKey('slcoin') || m.containsKey('scoin');
        if (has && _fromMap(m) > 0) return Transaction.abort();
        final now = DateTime.now().millisecondsSinceEpoch;
        m['slcoin'] = 10;
        m['scoin'] = 10;
        m['scoin_granted'] = true;
        m['scoin_updated'] = now;
        m['slcoin_updated'] = now;
        return Transaction.success(m);
      }, applyLocally: false);
      if (tx.committed) return 10;
      return await balance(uid);
    } catch (_) {
      return await balance(uid);
    }
  }

  /// Атомарное списание. true — деньги списаны.
  static Future<bool> spend(String uid, int amount) async {
    if (amount <= 0) return true;
    final r = await change(uid, -amount, requireFunds: true);
    return r >= 0;
  }

  /// Атомарное начисление. true — баланс обновлён.
  static Future<bool> add(String uid, int amount) async {
    if (amount <= 0) return true;
    final r = await change(uid, amount);
    return r >= 0;
  }

  /// Начисление с короткими повторами (используется при откате/возврате).
  static Future<bool> addRetry(String uid, int amount,
      {int attempts = 3}) async {
    if (amount <= 0) return true;
    for (var i = 0; i < attempts; i++) {
      if (await add(uid, amount)) return true;
      await Future.delayed(const Duration(milliseconds: 180));
    }
    return false;
  }
}

String newGiftInstanceId(String uid) {
  final ms = DateTime.now().millisecondsSinceEpoch;
  final suffix = uid.length >= 4 ? uid.substring(uid.length - 4) : uid;
  return 'g_${ms}_$suffix';
}

/// Канонические поля подарка в сообщении (плюс legacy-алиасы для старых клиентов).
Map<String, dynamic> canonicalGiftMessageFields(
    GiftDef def, String instanceId) {
  final text = encodeGiftText(def, instanceId);
  return {
    'content': text,
    'text': text,
    'type': 'gift',
    'media_url': def.id,
    'file_url': def.id,
    'gift_id': def.id,
    'gift_emoji': def.emoji,
    'gift_title': def.title,
    'gift_cost': def.cost,
    'gift_collectible': def.collectible,
    'gift_instance': instanceId,
    // legacy-алиасы для старых сборок мобильного клиента
    'gift_name': def.title,
    'gift_price': def.cost,
    'gift_sell': def.refund,
  };
}

/// Каноническая запись инвентаря user_gifts/$owner/$instanceId.
Map<String, dynamic> canonicalGiftInventoryRecord(
  GiftDef def,
  String instanceId, {
  required String fromId,
  required String fromName,
}) {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  return {
    'gift_id': def.id,
    'emoji': def.emoji,
    'title': def.title,
    'cost': def.cost,
    'collectible': def.collectible,
    'from_id': fromId,
    'from_name': fromName,
    'listed_price': 0,
    'created_at': nowMs,
    'created_at_ms': nowMs,
    // legacy-алиасы для старых сборок мобильного клиента
    'id': instanceId,
    'gift_emoji': def.emoji,
    'gift_name': def.title,
    'gift_price': def.cost,
    'gift_sell': def.refund,
    'visible': true,
  };
}

/// Атомарно продаёт подарок системы: сначала условно удаляет запись
/// (транзакция), затем начисляет половину стоимости. При ошибке начисления
/// возвращает запись обратно. Возвращает начисленную сумму или null.
Future<int?> sellOwnedGiftMobile(String uid, String instanceId) async {
  if (instanceId.isEmpty || instanceId == 'legacy') return null;
  final ref = FirebaseDatabase.instance.ref('user_gifts/$uid/$instanceId');
  Map<dynamic, dynamic>? captured;
  try {
    final tx = await ref.runTransaction((raw) {
      // null на первом вызове — кэш пуст; success(null) заставит сервер
      // повторить вызов с реальной записью и затем удалить её.
      if (raw == null) return Transaction.success(null);
      if (raw is! Map) return Transaction.abort();
      captured = Map<dynamic, dynamic>.from(raw);
      return Transaction.success(null);
    }, applyLocally: false);
    if (!tx.committed || captured == null) return null;
  } catch (_) {
    return null;
  }
  final info = giftInfoFromInventoryRecord(instanceId, captured ?? {});
  final refund = info.refund;
  final credit = await SCoin.claimCredit(uid, refund, 'sale_$instanceId');
  if (credit == -1) {
    try {
      if (captured != null) await ref.set(captured);
    } catch (_) {}
    return null;
  }
  // Подарок исчезает из магазина и предложений (best-effort, только свои узлы)
  try {
    await FirebaseDatabase.instance
        .ref('gift_shop/$uid/$instanceId')
        .remove();
  } catch (_) {}
  try {
    await FirebaseDatabase.instance
        .ref('gift_offers/$uid/$instanceId')
        .remove();
  } catch (_) {}
  return refund;
}

String newWalletTxId(String uid) {
  final ms = DateTime.now().millisecondsSinceEpoch;
  final suffix = uid.length >= 4 ? uid.substring(uid.length - 4) : uid;
  return 'w_${ms}_$suffix';
}

/// Безопасный перевод SCoin в рамках правил RTDB: отправитель атомарно
/// списывает свои SCoin и кладёт «чек» в gift_offers/$toUid/$txId/$fromUid
/// (этот узел может создать отправитель и удалить/получить получатель).
/// Получатель забирает чек через claimIncomingTransfers (однократно).
/// Возвращает txId или null при ошибке.
Future<String?> sendScoinTransferPending({
  required String fromUid,
  required String fromName,
  required String toUid,
  required int amount,
}) async {
  if (amount <= 0 || fromUid == toUid || toUid.isEmpty) return null;
  final txId = newWalletTxId(fromUid);
  final spent = await SCoin.spend(fromUid, amount);
  if (!spent) return null;
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  try {
    await FirebaseDatabase.instance
        .ref('gift_offers/$toUid/$txId/$fromUid')
        .set({
      'from_id': fromUid,
      'from_name': fromName,
      'kind': 'scoin_transfer',
      'amount': amount,
      'created_at': nowMs,
    });
  } catch (_) {
    await SCoin.claimCredit(fromUid, amount, 'transfer_refund_$txId');
    return null;
  }
  try {
    await FirebaseDatabase.instance.ref('slcoin_tx/$fromUid/$txId').set({
      'type': 'transfer',
      'amount': -amount,
      'to': toUid,
      'at': nowMs,
    });
  } catch (_) {}
  return txId;
}

/// Отмена ещё не полученного перевода (если сообщение не отправилось).
Future<bool> cancelScoinTransferPending({
  required String fromUid,
  required String toUid,
  required String txId,
  required int amount,
}) async {
  if (txId.isEmpty || amount <= 0) return false;
  final ref = FirebaseDatabase.instance
      .ref('gift_offers/$toUid/$txId/$fromUid');
  try {
    var removed = false;
    final tx = await ref.runTransaction((raw) {
      if (raw == null) return Transaction.success(null);
      if (raw is! Map) return Transaction.abort();
      removed = true;
      return Transaction.success(null);
    }, applyLocally: false);
    if (!tx.committed || !removed) return false;
    await SCoin.claimCredit(fromUid, amount, 'transfer_cancel_$txId');
    return true;
  } catch (_) {
    return false;
  }
}

/// Забирает входящие переводы SCoin (чеки) и начисляет их на баланс.
/// Возвращает сумму успешно полученных переводов.
Future<int> claimIncomingTransfers(String uid) async {
  var total = 0;
  try {
    final snap =
        await FirebaseDatabase.instance.ref('gift_offers/$uid').get();
    if (!snap.exists || snap.value is! Map) return 0;
    final root = Map<String, dynamic>.from(snap.value as Map);
    for (final entry in root.entries) {
      final txKey = entry.key;
      if (entry.value is! Map) continue;
      final offers = Map<String, dynamic>.from(entry.value as Map);
      for (final oe in offers.entries) {
        final fromUid = oe.key;
        if (oe.value is! Map) continue;
        final rec = Map<String, dynamic>.from(oe.value as Map);
        if ((rec['kind'] ?? '').toString() != 'scoin_transfer') continue;
        if ((rec['from_id'] ?? '').toString() != fromUid) continue;
        final amount = _giftInt(rec['amount'], 0);
        if (amount <= 0 || amount > SCoin._maxBalance) continue;
        final ref = FirebaseDatabase.instance
            .ref('gift_offers/$uid/$txKey/$fromUid');
        var removed = false;
        try {
          final tx = await ref.runTransaction((raw) {
            if (raw == null) return Transaction.success(null);
            if (raw is! Map) return Transaction.abort();
            removed = true;
            return Transaction.success(null);
          }, applyLocally: false);
          if (!tx.committed || !removed) continue;
        } catch (_) {
          continue;
        }
        final res = await SCoin.claimCredit(uid, amount, 'transfer_$txKey');
        if (res >= 0) {
          total += amount;
        } else if (res != -2) {
          try {
            await ref.set(rec);
          } catch (_) {}
        }
      }
    }
  } catch (_) {}
  return total;
}

Future<Profile> ensureWebProfile(User user) async {
  final ref = profilesRef().child(user.uid);
  try {
    final snap =
        await ref.get().timeout(const Duration(seconds: 8));
    if (snap.exists && snap.value is Map) {
      // выдать стартовые 10 SCoin при первом входе
      try {
        await SCoin.ensureStarter(user.uid);
      } catch (_) {}
      return Profile.fromMap(
          user.uid, Map<String, dynamic>.from(snap.value as Map));
    }
  } catch (e) {
    // permission — вернём локальный профиль
    return Profile(
      id: user.uid,
      firstName: user.displayName ?? 'User',
      username: user.email?.split('@').first ?? 'user',
      email: user.email,
    );
  }
  final username = (user.email?.split('@').first ?? user.uid.substring(0, 8))
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_]'), '');
  final data = {
    'id': user.uid,
    'email': user.email,
    'first_name': user.displayName ?? 'User',
    'last_name': '',
    'username': username,
    'color': '#4C7CF3',
    'avatar_url': user.photoURL,
    'bio': '',
    'slcoin': 10,
    'scoin': 10,
    'scoin_granted': true,
    'scoin_updated': DateTime.now().millisecondsSinceEpoch,
    'slcoin_updated': DateTime.now().millisecondsSinceEpoch,
    'created_at': DateTime.now().toIso8601String(),
  };
  try {
    await ref.set(data).timeout(const Duration(seconds: 8));
  } catch (_) {}
  return Profile.fromMap(user.uid, data);
}


const kSLineSystemUid = 'sline_system';

String slineSystemChatKey(String uid) => dmPairKey(uid, kSLineSystemUid);

/// Cloudflare Worker (Resend ключ ТОЛЬКО на Worker, не в приложении/GitHub)
const kSLineWorkerBase =
    'https://old-band-f00b.dimasik-228-dima-super.workers.dev';


Future<String?> resolveUserRealEmail(User user) async {
  final candidates = <String>[];
  try {
    final p = await loadProfile(user.uid);
    if (p?.email != null) candidates.add(p!.email!);
  } catch (_) {}
  try {
    final snap =
        await profilesRef().child(user.uid).child('email').get();
    if (snap.exists && snap.value != null) {
      candidates.add(snap.value.toString());
    }
  } catch (_) {}
  if (user.email != null) candidates.add(user.email!);
  try {
    // иногда email лежит в providerData
    for (final info in user.providerData) {
      if (info.email != null) candidates.add(info.email!);
    }
  } catch (_) {}
  for (final raw in candidates) {
    final e = raw.trim().toLowerCase();
    if (e.contains('@') && !isSyntheticPhoneEmail(e)) return e;
  }
  return null;
}

bool isSyntheticPhoneEmail(String? email) {
  final e = (email ?? '').trim().toLowerCase();
  if (e.isEmpty) return true;
  return e.endsWith('@phone.signal-line.local') ||
      e.endsWith('@signal-line.local') ||
      e.contains('phone.signal-line');
}

/// Нужна привязка реальной почты (рег. по номеру / нет email)
bool profileNeedsEmailBind(User user, Profile? p) {
  final em = (p?.email ?? user.email ?? '').trim();
  return isSyntheticPhoneEmail(em);
}

String hashSecondPin(String uid, String pin) {
  final bytes = utf8.encode('$uid|sline_second_pin|$pin');
  return sha256.convert(bytes).toString();
}

Future<void> saveSecondPin(String uid, String pin) async {
  final h = hashSecondPin(uid, pin);
  await FirebaseDatabase.instance.ref('user_second_pin/$uid').set({
    'hash': h,
    'updated_at': DateTime.now().millisecondsSinceEpoch,
    'len': pin.length,
  });
}

Future<bool> hasSecondPin(String uid) async {
  try {
    final s = await FirebaseDatabase.instance.ref('user_second_pin/$uid/hash').get();
    return s.exists && (s.value?.toString().isNotEmpty ?? false);
  } catch (_) {
    return false;
  }
}

Future<bool> verifySecondPin(String uid, String pin) async {
  if (pin.length < 4) return false;
  try {
    final s = await FirebaseDatabase.instance.ref('user_second_pin/$uid/hash').get();
    if (!s.exists) return false;
    return s.value.toString() == hashSecondPin(uid, pin);
  } catch (_) {
    return false;
  }
}

Future<void> clearSecondPin(String uid) async {
  try {
    await FirebaseDatabase.instance.ref('user_second_pin/$uid').remove();
  } catch (_) {}
}

/// Отправка письма через Worker (ключ Resend на сервере)
/// Результат отправки: null = ок, иначе текст ошибки
Future<String?> slSendEmailViaWorker({
  required String to,
  required String subject,
  required String html,
}) async {
  HttpClient? client;
  try {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return 'Нет сессии Firebase';
    final token = await user.getIdToken(true);
    if (token == null || token.isEmpty) return 'Нет Firebase token';

    final uri = Uri.parse('$kSLineWorkerBase/api/send-email');
    client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    final req = await client.postUrl(uri);
    req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');

    final payload = utf8.encode(jsonEncode({
      'to': to.trim().toLowerCase(),
      'subject': subject,
      'html': html,
      'from': 'SLine <onboarding@resend.dev>',
    }));
    req.contentLength = payload.length;
    req.add(payload);

    final resp = await req.close().timeout(const Duration(seconds: 25));
    final body = await resp.transform(utf8.decoder).join();
    final code = resp.statusCode;
    if (code >= 200 && code < 300) return null;

    // Разбор типичных ошибок Resend
    String detail = body;
    try {
      final m = jsonDecode(body);
      if (m is Map) {
        detail = (m['error'] ?? m['message'] ?? m['details'] ?? body).toString();
        if (m['details'] is Map) {
          detail = (m['details']['message'] ?? m['details']['name'] ?? detail).toString();
        }
      }
    } catch (_) {}
    if (code == 401) return 'Worker: нужен вход (401)';
    if (code == 403) {
      return 'Resend запретил отправку. На бесплатном плане письмо уходит только на email владельца аккаунта Resend, либо подтвердите свой домен.';
    }
    if (detail.toLowerCase().contains('resend_api_key')) {
      return 'На Worker не задан RESEND_API_KEY';
    }
    return 'HTTP $code: $detail';
  } catch (e) {
    return 'Сеть: $e';
  } finally {
    client?.close(force: true);
  }
}


Future<String?> slSendTelegramCodeViaWorker({
  required String code,
  String? uid,
}) async {
  HttpClient? client;
  try {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return 'Нет сессии Firebase';
    final token = await user.getIdToken(true);
    if (token == null || token.isEmpty) return 'Нет Firebase token';
    final uri = Uri.parse('$kSLineWorkerBase/api/telegram/send-code');
    client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    final req = await client.postUrl(uri);
    req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    req.add(utf8.encode(jsonEncode({
      'code': code,
      'uid': uid ?? user.uid,
    })));
    final res = await req.close().timeout(const Duration(seconds: 25));
    final body = await res.transform(utf8.decoder).join();
    Map<String, dynamic>? m;
    try {
      final j = jsonDecode(body);
      if (j is Map) m = Map<String, dynamic>.from(j);
    } catch (_) {}
    // 200 OK или 404 code_queued — код валиден
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final rc = (m?['code'] ?? '').toString();
      if (rc.length >= 4 && rc != code) return 'SYNC:$rc';
      return null;
    }
    if (m != null) {
      if (m['error'] == 'telegram_not_linked') {
        final rc = (m['code'] ?? '').toString();
        if (rc.length >= 4 && rc != code) return 'SYNC:$rc';
        return 'not_linked';
      }
      if (m['message'] != null) return m['message'].toString();
      if (m['error'] != null) return m['error'].toString();
    }
    return 'Telegram HTTP ${res.statusCode}: $body';
  } catch (e) {
    return '$e';
  } finally {
    try {
      client?.close(force: true);
    } catch (_) {}
  }
}

String slineTelegramBotLink(String uid) =>
    'https://t.me/SLineCodesBot?start=${Uri.encodeComponent(uid)}';

Future<String?> slSendLoginEmailCode(String toEmail, String code) async {
  return slSendEmailViaWorker(
    to: toEmail,
    subject: 'Код SLine: $code',
    html:
        '<p>Ваш код для <strong>SLine</strong>: <strong style="font-size:20px">$code</strong></p>'
        '<p>Никому не сообщайте этот код.</p>',
  );
}



Profile slineSystemProfile() => Profile(
      id: kSLineSystemUid,
      firstName: 'SLine',
      lastName: '',
      username: 'sline',
      color: '#4C7CF3',
      bio: 'Служба уведомлений SLine',
      avatarUrl: 'asset:assets/icon/app_icon.png',
    );


const _kSessionTwoDaysMs = 2 * 24 * 60 * 60 * 1000;
/// Сеанс удаляется после 12 месяцев без активности
const _kSessionTwelveMonthsMs = 365 * 24 * 60 * 60 * 1000;

String _mobileSessionDeviceId() {
  // стабильный id устройства на установку
  return 'android_${DateTime.now().millisecondsSinceEpoch}';
}

Future<String> slLocalDeviceId() async {
  try {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/sl_session_device_id.txt');
    if (await f.exists()) {
      final id = (await f.readAsString()).trim();
      if (id.isNotEmpty) return id;
    }
    final id = 'android_${DateTime.now().millisecondsSinceEpoch}';
    await f.writeAsString(id);
    return id;
  } catch (_) {
    return 'android_${DateTime.now().millisecondsSinceEpoch}';
  }
}

/// Обновить сеанс. Возвращает deviceId.
Future<String> slTouchUserSession(String uid, {bool announceLogin = false}) async {
  if (uid.isEmpty) return '';
  try {
    try {
      await slPruneOldSessions(uid)
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
    final id = await slLocalDeviceId();
    final ref = FirebaseDatabase.instance.ref('user_sessions/$uid/$id');
    await ref
        .update({
          'last_active': DateTime.now().millisecondsSinceEpoch,
          'device': 'Android / SLine App',
          'platform': 'android',
          'updated_at': DateTime.now().toIso8601String(),
        })
        .timeout(const Duration(seconds: 6));
    if (announceLogin) {
      await slPublishSecurityAlert(
        uid: uid,
        sessionId: id,
        device: 'Android / SLine App',
        place: 'Неизвестно',
      );
    }
    return id;
  } catch (_) {
    return '';
  }
}


Future<void> slNotifyTelegramLogin({required String device, required String place}) async {
  try {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    final token = await u.getIdToken();
    await http.post(
      Uri.parse('https://old-band-f00b.dimasik-228-dima-super.workers.dev/api/telegram/notify-login'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({'uid': u.uid, 'device': device, 'place': place}),
    );
  } catch (_) {}
}

/// Алерт для других устройств (баннер + сообщение в SLine)
Future<void> slPublishSecurityAlert({
  required String uid,
  required String sessionId,
  required String device,
  required String place,
}) async {
  if (uid.isEmpty || sessionId.isEmpty) return;
  try {
    // Сообщение в чат SLine — всегда
    try {
      final un = (await loadProfile(uid))?.username ?? 'user';
      await sendSLineSystemMessage(
        uid,
        formatSLineNewDeviceMessage(
          username: un,
          device: device,
          place: place,
        ),
      );
    } catch (_) {}

    // Баннер на других устройствах — только если есть другие сеансы
    final snap =
        await FirebaseDatabase.instance.ref('user_sessions/$uid').get();
    var other = false;
    if (snap.exists && snap.value is Map) {
      for (final e in (snap.value as Map).entries) {
        if (e.key.toString() != sessionId) {
          other = true;
          break;
        }
      }
    }
    if (!other) return;
    final alertRef =
        FirebaseDatabase.instance.ref('security_alerts/$uid').push();
    await alertRef.set({
      'session_id': sessionId,
      'device': device,
      'place': place,
      'platform': 'android',
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'status': 'pending',
    });
  } catch (_) {}
}

Future<void> slConfirmSecurityAlert(String uid, String alertId) async {
  try {
    await FirebaseDatabase.instance
        .ref('security_alerts/$uid/$alertId')
        .update({
      'status': 'confirmed',
      'resolved_at': DateTime.now().millisecondsSinceEpoch,
    });
  } catch (_) {}
}

Future<void> slRejectSecurityAlert(String uid, String alertId, String sessionId) async {
  try {
    await FirebaseDatabase.instance
        .ref('security_alerts/$uid/$alertId')
        .update({
      'status': 'rejected',
      'resolved_at': DateTime.now().millisecondsSinceEpoch,
    });
    if (sessionId.isNotEmpty) {
      await FirebaseDatabase.instance
          .ref('user_sessions/$uid/$sessionId')
          .remove();
    }
  } catch (_) {}
}


/// true = есть сеанс активный за 2 дня → нужен код SLine
/// Всегда запрашивать код из SLine / резервный при входе (после пароля).
/// Удаляет сеансы без активности 12+ месяцев. Возвращает число оставшихся (чужих+своих).
Future<int> slPruneOldSessions(String uid) async {
  if (uid.isEmpty) return 0;
  var left = 0;
  try {
    final ref = FirebaseDatabase.instance.ref('user_sessions/$uid');
    final snap = await ref.get();
    if (!snap.exists || snap.value is! Map) return 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final e in (snap.value as Map).entries) {
      if (e.value is! Map) continue;
      final m = Map<String, dynamic>.from(e.value as Map);
      final la = int.tryParse(
              (m['last_active'] ?? m['lastActive'] ?? m['ts'] ?? 0).toString()) ??
          0;
      if (la > 0 && (now - la) >= _kSessionTwelveMonthsMs) {
        try {
          await ref.child(e.key.toString()).remove();
        } catch (_) {}
      } else {
        left++;
      }
    }
  } catch (_) {}
  // legacy path
  try {
    final ref = FirebaseDatabase.instance.ref('sessions/$uid');
    final snap = await ref.get();
    if (snap.exists && snap.value is Map) {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final e in (snap.value as Map).entries) {
        if (e.value is! Map) continue;
        final m = Map<String, dynamic>.from(e.value as Map);
        final la = int.tryParse(
                (m['last_active'] ?? m['lastActive'] ?? m['ts'] ?? 0)
                    .toString()) ??
            0;
        if (la > 0 && (now - la) >= _kSessionTwelveMonthsMs) {
          try {
            await ref.child(e.key.toString()).remove();
          } catch (_) {}
        }
      }
    }
  } catch (_) {}
  return left;
}

/// Код нужен, если есть хотя бы один сеанс **другого** устройства (после очистки 12 мес.).
/// Нет сеансов → вход без кода.
Future<bool> slNeedSLineCode(String uid) async {
  if (uid.isEmpty) return false;
  try {
    await slPruneOldSessions(uid);
    String myId = '';
    try {
      myId = await slLocalDeviceId();
    } catch (_) {}
    final snap =
        await FirebaseDatabase.instance.ref('user_sessions/$uid').get();
    if (!snap.exists || snap.value is! Map) return false;
    for (final e in (snap.value as Map).entries) {
      final sid = e.key.toString();
      if (myId.isNotEmpty && sid == myId) continue;
      if (e.value is! Map) continue;
      // любой оставшийся чужой сеанс → нужен код
      return true;
    }
    return false;
  } catch (_) {
    return false;
  }
}

Future<void> ensureSLineSystemChat(String uid) async {
  if (uid.isEmpty || uid == kSLineSystemUid) return;
  final key = slineSystemChatKey(uid);
  try {
    await FirebaseDatabase.instance.ref('user_chat_index/$uid/$key').set({
      't': true,
      'peer': kSLineSystemUid,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  } catch (_) {
    try {
      await FirebaseDatabase.instance.ref('user_chat_index/$uid/$key').set(true);
    } catch (_) {}
  }
  // Профиль системы: создать если нет (rules: !data.exists())
  try {
    final pref = FirebaseDatabase.instance.ref('tables/profiles/$kSLineSystemUid');
    final snap = await pref.get();
    if (!snap.exists) {
      await pref.set({
        'id': kSLineSystemUid,
        'username': 'sline',
        'first_name': 'SLine',
        'last_name': '',
        'color': '#4C7CF3',
        'bio': 'Служба уведомлений SLine',
      });
    }
  } catch (_) {}
}


// ─── Коды входа ──────────────────────────────────────────────
/// Криптографически случайный 6-значный код (не Date.now()).
String generateLoginCode() =>
    (100000 + math.Random.secure().nextInt(900000)).toString();

// ─── Резервные коды (recovery) ───────────────────────────────
List<String> generateRecoveryCodes({int count = 8}) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final rnd = math.Random.secure();
  String chunk() =>
      List.generate(4, (_) => alphabet[rnd.nextInt(alphabet.length)]).join();
  final out = <String>[];
  final seen = <String>{};
  while (out.length < count) {
    final c = '${chunk()}-${chunk()}';
    if (seen.add(c)) out.add(c);
  }
  return out;
}

String hashRecoveryCode(String uid, String code) {
  final n = code.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
  return sha256.convert(utf8.encode('$uid:$n')).toString();
}

Future<void> saveRecoveryCodes(String uid, List<String> codes) async {
  if (uid.isEmpty || codes.isEmpty) return;
  final hashes = <String, dynamic>{};
  for (final c in codes) {
    final h = hashRecoveryCode(uid, c);
    hashes[h] = {
      'used': false,
      'created': DateTime.now().millisecondsSinceEpoch,
    };
  }
  await FirebaseDatabase.instance.ref('user_recovery_codes/$uid').set({
    'generated_at': DateTime.now().millisecondsSinceEpoch,
    'count': codes.length,
    'hashes': hashes,
  });
}

Future<bool> consumeRecoveryCode(String uid, String code) async {
  if (uid.isEmpty || code.trim().isEmpty) return false;
  final h = hashRecoveryCode(uid, code.trim());
  try {
    final ref =
        FirebaseDatabase.instance.ref('user_recovery_codes/$uid/hashes/$h');
    final snap = await ref.get();
    if (!snap.exists || snap.value is! Map) return false;
    final m = Map<String, dynamic>.from(snap.value as Map);
    if (m['used'] == true) return false;
    await ref.update({
      'used': true,
      'used_at': DateTime.now().millisecondsSinceEpoch,
    });
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> hasRecoveryCodes(String uid) async {
  try {
    final snap = await FirebaseDatabase.instance
        .ref('user_recovery_codes/$uid/hashes')
        .get();
    if (!snap.exists || snap.value is! Map) return false;
    for (final e in (snap.value as Map).entries) {
      if (e.value is Map && (e.value as Map)['used'] != true) return true;
    }
  } catch (_) {}
  return false;
}

Future<void> sendSLineSystemMessage(String toUid, String text) async {
  if (toUid.isEmpty || text.trim().isEmpty) return;
  final key = slineSystemChatKey(toUid);
  await ensureSLineSystemChat(toUid);
  final now = DateTime.now();
  final ms = now.millisecondsSinceEpoch;
  final base = <String, dynamic>{
    'type': 'text',
    'content': text,
    'text': text,
    'from_sline': true,
    'system_notice': true,
    'created_at': now.toIso8601String(),
    'created_at_ms': ms,
  };

  Future<bool> pushChat(Map<String, dynamic> body) async {
    try {
      final ref = FirebaseDatabase.instance.ref('chat_msgs/$key').push();
      body['id'] = ref.key;
      await ref.set(body);
      return true;
    } catch (_) {
      return false;
    }
  }

  // 1) от sline_system (входящее)
  var ok = await pushChat({
    ...base,
    'sender_id': kSLineSystemUid,
    'receiver_id': toUid,
  });
  // 2) fallback: от пользователя с флагом from_sline (rules всегда пускают sender==auth.uid)
  if (!ok) {
    ok = await pushChat({
      ...base,
      'sender_id': toUid,
      'receiver_id': kSLineSystemUid,
    });
  }
  // 3) tables/messages больше не используется: глобальный инбокс закрыт,
  // discovery идёт через user_chat_index.
  // Индекс как map (не boolean) — иначе update ломается
  try {
    await FirebaseDatabase.instance.ref('user_chat_index/$toUid/$key').set({
      't': true,
      'last_msg': text.length > 80 ? '${text.substring(0, 80)}…' : text,
      'updated_at': ms,
      'peer': kSLineSystemUid,
    });
  } catch (_) {
    try {
      await FirebaseDatabase.instance.ref('user_chat_index/$toUid/$key').set(true);
    } catch (_) {}
  }
}

String formatSLineLoginCodeMessage(String code) {
  return 'Код для входа в SLine: $code. Не давайте код никому, даже если его требуют от имени SLine!\n\n'
      '❗️Этот код используется для входа в Ваш аккаунт в SLine. Он не может быть использован для чего-либо ещё.\n\n'
      'Если Вы не запрашивали код для входа, проигнорируйте это сообщение.';
}

String formatSLineNewDeviceMessage({
  required String username,
  required String device,
  required String place,
  DateTime? when,
}) {
  final t = when ?? DateTime.now().toUtc();
  final dd = t.day.toString().padLeft(2, '0');
  final mm = t.month.toString().padLeft(2, '0');
  final yyyy = t.year.toString();
  final hh = t.hour.toString().padLeft(2, '0');
  final mi = t.minute.toString().padLeft(2, '0');
  final ss = t.second.toString().padLeft(2, '0');
  final un = username.startsWith('@') ? username : '@$username';
  return 'Вход с нового устройства. $un, мы обнаружили вход в Ваш аккаунт с нового устройства $dd/$mm/$yyyy в $hh:$mi:$ss UTC.\n\n'
      'Устройство: $device\n'
      'Место входа: $place\n\n'
      'Если это были не Вы, как можно скорее перейдите в Настройки > Устройства (или Конфиденциальность > Активные сеансы) и завершите новый сеанс.';
}

Future<Profile?> loadProfile(String uid) async {
  if (uid == kSLineSystemUid) return slineSystemProfile();
  try {
    final snap = await profilesRef().child(uid).get();
    if (snap.exists && snap.value is Map) {
      return Profile.fromMap(uid, Map<String, dynamic>.from(snap.value as Map));
    }
  } catch (_) {}
  return null;
}

/// true, если username уже занят (profiles)
Future<bool> isUsernameTaken(String username, {String? excludeUid}) async {
  final u = username.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
  if (u.isEmpty) return false;
  try {
    final snap = await profilesRef()
        .orderByChild('username')
        .equalTo(u)
        .limitToFirst(5)
        .get();
    if (snap.exists && snap.value is Map) {
      for (final e in (snap.value as Map).entries) {
        final id = e.key.toString();
        if (excludeUid != null && id == excludeUid) continue;
        if (e.value is Map) {
          final un = (e.value as Map)['username']?.toString().toLowerCase() ?? '';
          if (un == u) return true;
        }
      }
    }
  } catch (_) {}
  // fallback: скан (на случай без индекса)
  try {
    final snap = await profilesRef().limitToFirst(800).get();
    if (snap.exists && snap.value is Map) {
      for (final e in (snap.value as Map).entries) {
        final id = e.key.toString();
        if (excludeUid != null && id == excludeUid) continue;
        if (e.value is! Map) continue;
        final un =
            (e.value as Map)['username']?.toString().toLowerCase() ?? '';
        if (un == u) return true;
      }
    }
  } catch (_) {}
  return false;
}

/// true, если slug группы/канала занят
Future<bool> isSlugTaken(String slug, {String? excludeId}) async {
  final s = slug.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
  if (s.isEmpty) return false;
  try {
    for (final path in ['channels', 'groups']) {
      final snap = await FirebaseDatabase.instance
          .ref(path)
          .orderByChild('slug')
          .equalTo(s)
          .limitToFirst(3)
          .get();
      if (snap.exists && snap.value is Map) {
        for (final e in (snap.value as Map).entries) {
          if (excludeId != null && e.key.toString() == excludeId) continue;
          return true;
        }
      }
      final snap2 = await FirebaseDatabase.instance
          .ref(path)
          .orderByChild('username')
          .equalTo(s)
          .limitToFirst(3)
          .get();
      if (snap2.exists && snap2.value is Map) {
        for (final e in (snap2.value as Map).entries) {
          if (excludeId != null && e.key.toString() == excludeId) continue;
          return true;
        }
      }
    }
  } catch (_) {}
  return false;
}

Future<List<Profile>> searchProfiles(String query,
    {String? excludeUid, int limit = 40}) async {
  final q = query.trim().toLowerCase().replaceAll('@', '');
  if (q.length < 2) return [];
  final byId = <String, Profile>{};
  try {
    final snap = await profilesRef()
        .orderByChild('username')
        .equalTo(q)
        .limitToFirst(limit)
        .get();
    if (snap.exists && snap.value is Map) {
      Map<String, dynamic>.from(snap.value as Map).forEach((k, v) {
        if (v is Map) {
          final id = (v['id'] ?? k).toString();
          if (excludeUid != null && id == excludeUid) return;
          byId[id] = Profile.fromMap(id, Map<String, dynamic>.from(v));
        }
      });
    }
  } catch (_) {}
  try {
    final snap = await profilesRef().limitToFirst(500).get();
    if (snap.exists && snap.value is Map) {
      for (final e in (snap.value as Map).entries) {
        final id = e.key.toString();
        if (excludeUid != null && id == excludeUid) continue;
        if (e.value is! Map) continue;
        final p = Profile.fromMap(id, Map<String, dynamic>.from(e.value as Map));
        final hay =
            '${p.username} ${p.displayName} ${p.email ?? ''} ${p.bio ?? ''}'
                .toLowerCase();
        if (hay.contains(q)) byId[id] = p;
      }
    }
  } catch (_) {}
  return byId.values.take(limit).toList();
}


class StoryItem {
  final String id;
  final String userId;
  final String? mediaUrl;
  final String type;
  final DateTime? expiresAt;
  StoryItem({
    required this.id,
    required this.userId,
    this.mediaUrl,
    this.type = 'image',
    this.expiresAt,
  });
  bool get isActive {
    if (expiresAt == null) return true;
    return expiresAt!.isAfter(DateTime.now());
  }

  factory StoryItem.fromMap(String id, Map data) {
    DateTime? exp;
    final raw = data['expires_at'];
    if (raw != null) {
      exp = DateTime.tryParse(raw.toString());
      if (exp == null) {
        final n = int.tryParse(raw.toString());
        if (n != null) {
          exp = DateTime.fromMillisecondsSinceEpoch(
              n > 1000000000000 ? n : n * 1000);
        }
      }
    }
    return StoryItem(
      id: id,
      userId: (data['user_id'] ?? '').toString(),
      mediaUrl: (data['media_url'] ?? data['url'])?.toString(),
      type: (data['type'] ?? 'image').toString(),
      expiresAt: exp,
    );
  }
}

String permissionHelp(Object e) {
  final s = e.toString();
  // Как на вебе: permission-denied не показываем пользователю
  if (s.contains('permission-denied') ||
      s.contains('Permission denied') ||
      s.contains('PERMISSION_DENIED')) {
    return '';
  }
  return s;
}

/// Текст ошибки без служебного префикса «Exception: ».
String slErrorText(Object e) {
  var s = e.toString();
  const p = 'Exception: ';
  if (s.startsWith(p)) s = s.substring(p.length);
  return s;
}

bool _isPermError(Object e) {
  final s = e.toString();
  return s.contains('permission-denied') ||
      s.contains('Permission denied') ||
      s.contains('PERMISSION_DENIED');
}

/// Активация нового аккаунта: пишет `verified_users/$uid = true` только при
/// доверенном сигнале, который нельзя подделать с клиента:
///  1) Firebase `email_verified` (пользователь перешёл по ссылке из письма);
///  2) `telegram_links/$uid/linked == true` (пишет только Worker после
///     подтверждения номера в Telegram).
/// Правила RTDB разрешают self-write только в этих случаях и только при
/// наличии профиля. Повторный вызов безопасен (idempotent).
Future<bool> ensureAccountActivated([String? uid]) async {
  try {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return false;
    if (uid != null && uid != user.uid) return false;
    final id = user.uid;
    final flag = await FirebaseDatabase.instance
        .ref('verified_users/$id')
        .get()
        .timeout(const Duration(seconds: 6));
    if (flag.exists && flag.value == true) return true;
    var trusted = user.emailVerified;
    if (!trusted) {
      try {
        await user.reload().timeout(const Duration(seconds: 8));
      } catch (_) {}
      trusted = FirebaseAuth.instance.currentUser?.emailVerified == true;
    }
    if (!trusted) {
      try {
        final tl = await FirebaseDatabase.instance
            .ref('telegram_links/$id/linked')
            .get()
            .timeout(const Duration(seconds: 6));
        final v = tl.value;
        trusted = tl.exists &&
            (v == true ||
                v == 1 ||
                v?.toString().toLowerCase() == 'true' ||
                v?.toString() == '1');
      } catch (_) {}
    }
    if (!trusted) return false;
    try {
      await FirebaseAuth.instance.currentUser
          ?.getIdToken(true)
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
    await FirebaseDatabase.instance
        .ref('verified_users/$id')
        .set(true)
        .timeout(const Duration(seconds: 8));
    return true;
  } catch (_) {
    return false;
  }
}

/// Диалог подтверждения email для активации нового аккаунта.
class SLineEmailVerifyDialog extends StatefulWidget {
  final String uid;
  final String email;
  const SLineEmailVerifyDialog({
    super.key,
    required this.uid,
    required this.email,
  });
  @override
  State<SLineEmailVerifyDialog> createState() => _SLineEmailVerifyDialogState();
}

class _SLineEmailVerifyDialogState extends State<SLineEmailVerifyDialog> {
  bool _busy = false;
  bool _resent = false;
  String? _hint;

  Future<void> _resend() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _hint = null;
    });
    try {
      final u = FirebaseAuth.instance.currentUser;
      if (u == null || u.uid != widget.uid) {
        if (mounted) setState(() => _hint = 'Сессия не найдена. Перезайдите в аккаунт.');
        return;
      }
      await u.sendEmailVerification().timeout(const Duration(seconds: 12));
      if (mounted) setState(() => _resent = true);
    } catch (_) {
      if (mounted) {
        setState(() => _hint = 'Не удалось отправить письмо. Попробуйте чуть позже.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _hint = null;
    });
    try {
      final ok = await ensureAccountActivated(widget.uid);
      if (ok) {
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
      if (mounted) {
        setState(() => _hint =
            'Email пока не подтверждён. Перейдите по ссылке из письма и нажмите «Я подтвердил» ещё раз.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.mark_email_read_outlined, color: Color(0xFF2AABEE)),
          SizedBox(width: 10),
          Expanded(child: Text('Подтвердите email')),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Аккаунт создан. Мы отправили письмо со ссылкой на ${widget.email}. '
              'Перейдите по ссылке, чтобы активировать чаты, поиск людей, стикеры и подарки.',
              style: const TextStyle(fontSize: 13.5, height: 1.4),
            ),
            if (_resent) ...[
              const SizedBox(height: 10),
              const Text(
                'Письмо отправлено ещё раз. Проверьте «Спам», если его нет во «Входящих».',
                style: TextStyle(fontSize: 12, color: Colors.green),
              ),
            ],
            if (_hint != null) ...[
              const SizedBox(height: 10),
              Text(
                _hint!,
                style: const TextStyle(fontSize: 12, color: Colors.redAccent),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Позже'),
        ),
        TextButton(
          onPressed: _busy ? null : _resend,
          child: const Text('Отправить ещё раз'),
        ),
        FilledButton(
          onPressed: _busy ? null : _check,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Я подтвердил'),
        ),
      ],
    );
  }
}

// ── login ───────────────────────────────────────────────────
/// Подтверждение регистрации в Telegram: привязка номера через @SLineCodesBot.
/// Окно не блокирует вход: аккаунт уже создан, код входа при регистрации не нужен.
class SLineTelegramConfirmDialog extends StatefulWidget {
  final String uid;
  final String phone;
  const SLineTelegramConfirmDialog({
    super.key,
    required this.uid,
    required this.phone,
  });
  @override
  State<SLineTelegramConfirmDialog> createState() =>
      _SLineTelegramConfirmDialogState();
}

class _SLineTelegramConfirmDialogState extends State<SLineTelegramConfirmDialog> {
  Timer? _poll;
  bool _busy = false;
  bool checking = false;
  bool linked = false;
  String? hint;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _check(silent: true),
    );
    _check(silent: true);
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _check({bool silent = false}) async {
    if (_busy || linked) return;
    _busy = true;
    if (!silent) {
      setState(() {
        checking = true;
        hint = null;
      });
    }
    try {
      final u = FirebaseAuth.instance.currentUser;
      if (u == null || u.uid != widget.uid) {
        if (!silent && mounted) {
          setState(() => hint = 'Сессия не найдена. Перезайдите в аккаунт.');
        }
        return;
      }
      // Бот пишет привязку в Firebase RTDB (service account). Читаем напрямую:
      // workers.dev в некоторых сетях недоступен без VPN.
      final snap = await FirebaseDatabase.instance
          .ref('telegram_links/${widget.uid}/linked')
          .get()
          .timeout(const Duration(seconds: 12));
      final v = snap.value;
      final isLinked = snap.exists &&
          (v == true ||
              v == 1 ||
              v?.toString().toLowerCase() == 'true' ||
              v?.toString() == '1');
      if (isLinked) {
        // Привязка Telegram — доверенный сигнал: активируем аккаунт до выхода.
        try {
          await ensureAccountActivated(widget.uid);
        } catch (_) {}
        if (!mounted) return;
        setState(() {
          linked = true;
          checking = false;
          hint = null;
        });
        await Future.delayed(const Duration(milliseconds: 800));
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
      if (!silent && mounted) {
        setState(() => hint =
            'Номер пока не привязан. Отправьте свой контакт боту и нажмите «Проверить».');
      }
    } catch (_) {
      if (!silent && mounted) {
        setState(() => hint = 'Не удалось проверить. Проверьте интернет.');
      }
    } finally {
      _busy = false;
      if (mounted && !silent) setState(() => checking = false);
    }
  }

  Future<void> _openBot() async {
    try {
      final ok = await launchUrl(
        Uri.parse(slineTelegramBotLink(widget.uid)),
        mode: LaunchMode.externalApplication,
      );
      if (!ok && mounted) {
        setState(() => hint = 'Не удалось открыть Telegram.');
      }
    } catch (_) {
      if (mounted) setState(() => hint = 'Не удалось открыть Telegram.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.verified_user_outlined, color: Color(0xFF2AABEE)),
          SizedBox(width: 10),
          Expanded(child: Text('Подтвердите номер в Telegram')),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (linked) ...[
              const Icon(Icons.check_circle, color: Color(0xFF22C55E), size: 54),
              const SizedBox(height: 12),
              const Text(
                'Номер подтверждён. Регистрация завершена — можно пользоваться SLine.',
                textAlign: TextAlign.center,
              ),
            ] else ...[
              Text(
                'Аккаунт SLine создан. Чтобы подтвердить номер ${widget.phone} и получать коды входа в Telegram, откройте @SLineCodesBot и нажмите «Отправить мой номер».',
                style: const TextStyle(fontSize: 13.5, height: 1.4),
              ),
              const SizedBox(height: 10),
              const Text(
                'Подтверждение входа в приложение не требуется.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              if (hint != null) ...[
                const SizedBox(height: 10),
                Text(
                  hint!,
                  style: const TextStyle(fontSize: 12, color: Colors.redAccent),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: linked
          ? null
          : [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Позже'),
              ),
              TextButton(
                onPressed: checking ? null : () => _check(),
                child: checking
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Проверить'),
              ),
              FilledButton.icon(
                onPressed: _openBot,
                icon: const Icon(Icons.send, size: 18),
                label: const Text('Открыть Telegram'),
              ),
            ],
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with TickerProviderStateMixin {
  final emailC = TextEditingController();
  final phoneC = TextEditingController();
  /// Код страны (не только +7)
  String _ccCode = '+7';
  String _ccDigits = '7';
  String _ccFlag = '🇷🇺';
  String _ccLabel = 'Россия';
  final passC = TextEditingController();
  final nameC = TextEditingController();
  final userC = TextEditingController();
  bool isLogin = true, loading = false, obscure = true;
  /// Согласие с политикой и офертой (только регистрация)
  bool acceptedTerms = false;
  /// 0 = email/pass, 1 = имя+username (только регистрация)
  int regStep = 0;
  String? error;
  late final AnimationController _logoCtrl;
  late final AnimationController _cardCtrl;
  late final AnimationController _blobCtrl;
  late final AnimationController _pulseCtrl;
  late final AnimationController _shimmerCtrl;

  /// Показать email, если телефон пустой
  bool get _showEmail => phoneC.text.trim().isEmpty;
  /// Показать телефон, если email пустой
  bool get _showPhone => emailC.text.trim().isEmpty;

  void _onContactChanged() {
    if (mounted) setState(() {});
  }

  static final _countries = <Map<String, String>>[
    {'code': '+1', 'digits': '1', 'flag': '🇺🇸', 'label': 'США / Канада'},
    {'code': '+7', 'digits': '7', 'flag': '🇷🇺', 'label': 'Россия'},
    {'code': '+7', 'digits': '7', 'flag': '🇰🇿', 'label': 'Казахстан'},
    {'code': '+20', 'digits': '20', 'flag': '🇪🇬', 'label': 'Египет'},
    {'code': '+27', 'digits': '27', 'flag': '🇿🇦', 'label': 'ЮАР'},
    {'code': '+30', 'digits': '30', 'flag': '🇬🇷', 'label': 'Греция'},
    {'code': '+31', 'digits': '31', 'flag': '🇳🇱', 'label': 'Нидерланды'},
    {'code': '+32', 'digits': '32', 'flag': '🇧🇪', 'label': 'Бельгия'},
    {'code': '+33', 'digits': '33', 'flag': '🇫🇷', 'label': 'Франция'},
    {'code': '+34', 'digits': '34', 'flag': '🇪🇸', 'label': 'Испания'},
    {'code': '+36', 'digits': '36', 'flag': '🇭🇺', 'label': 'Венгрия'},
    {'code': '+39', 'digits': '39', 'flag': '🇮🇹', 'label': 'Италия'},
    {'code': '+40', 'digits': '40', 'flag': '🇷🇴', 'label': 'Румыния'},
    {'code': '+41', 'digits': '41', 'flag': '🇨🇭', 'label': 'Швейцария'},
    {'code': '+43', 'digits': '43', 'flag': '🇦🇹', 'label': 'Австрия'},
    {'code': '+44', 'digits': '44', 'flag': '🇬🇧', 'label': 'Великобритания'},
    {'code': '+45', 'digits': '45', 'flag': '🇩🇰', 'label': 'Дания'},
    {'code': '+46', 'digits': '46', 'flag': '🇸🇪', 'label': 'Швеция'},
    {'code': '+47', 'digits': '47', 'flag': '🇳🇴', 'label': 'Норвегия'},
    {'code': '+48', 'digits': '48', 'flag': '🇵🇱', 'label': 'Польша'},
    {'code': '+49', 'digits': '49', 'flag': '🇩🇪', 'label': 'Германия'},
    {'code': '+51', 'digits': '51', 'flag': '🇵🇪', 'label': 'Перу'},
    {'code': '+52', 'digits': '52', 'flag': '🇲🇽', 'label': 'Мексика'},
    {'code': '+54', 'digits': '54', 'flag': '🇦🇷', 'label': 'Аргентина'},
    {'code': '+55', 'digits': '55', 'flag': '🇧🇷', 'label': 'Бразилия'},
    {'code': '+56', 'digits': '56', 'flag': '🇨🇱', 'label': 'Чили'},
    {'code': '+57', 'digits': '57', 'flag': '🇨🇴', 'label': 'Колумбия'},
    {'code': '+58', 'digits': '58', 'flag': '🇻🇪', 'label': 'Венесуэла'},
    {'code': '+60', 'digits': '60', 'flag': '🇲🇾', 'label': 'Малайзия'},
    {'code': '+61', 'digits': '61', 'flag': '🇦🇺', 'label': 'Австралия'},
    {'code': '+62', 'digits': '62', 'flag': '🇮🇩', 'label': 'Индонезия'},
    {'code': '+63', 'digits': '63', 'flag': '🇵🇭', 'label': 'Филиппины'},
    {'code': '+64', 'digits': '64', 'flag': '🇳🇿', 'label': 'Новая Зеландия'},
    {'code': '+65', 'digits': '65', 'flag': '🇸🇬', 'label': 'Сингапур'},
    {'code': '+66', 'digits': '66', 'flag': '🇹🇭', 'label': 'Таиланд'},
    {'code': '+81', 'digits': '81', 'flag': '🇯🇵', 'label': 'Япония'},
    {'code': '+82', 'digits': '82', 'flag': '🇰🇷', 'label': 'Южная Корея'},
    {'code': '+84', 'digits': '84', 'flag': '🇻🇳', 'label': 'Вьетнам'},
    {'code': '+86', 'digits': '86', 'flag': '🇨🇳', 'label': 'Китай'},
    {'code': '+90', 'digits': '90', 'flag': '🇹🇷', 'label': 'Турция'},
    {'code': '+91', 'digits': '91', 'flag': '🇮🇳', 'label': 'Индия'},
    {'code': '+92', 'digits': '92', 'flag': '🇵🇰', 'label': 'Пакистан'},
    {'code': '+93', 'digits': '93', 'flag': '🇦🇫', 'label': 'Афганистан'},
    {'code': '+94', 'digits': '94', 'flag': '🇱🇰', 'label': 'Шри-Ланка'},
    {'code': '+95', 'digits': '95', 'flag': '🇲🇲', 'label': 'Мьянма'},
    {'code': '+98', 'digits': '98', 'flag': '🇮🇷', 'label': 'Иран'},
    {'code': '+211', 'digits': '211', 'flag': '🇸🇸', 'label': 'Южный Судан'},
    {'code': '+212', 'digits': '212', 'flag': '🇲🇦', 'label': 'Марокко'},
    {'code': '+213', 'digits': '213', 'flag': '🇩🇿', 'label': 'Алжир'},
    {'code': '+216', 'digits': '216', 'flag': '🇹🇳', 'label': 'Тунис'},
    {'code': '+218', 'digits': '218', 'flag': '🇱🇾', 'label': 'Ливия'},
    {'code': '+220', 'digits': '220', 'flag': '🇬🇲', 'label': 'Гамбия'},
    {'code': '+221', 'digits': '221', 'flag': '🇸🇳', 'label': 'Сенегал'},
    {'code': '+234', 'digits': '234', 'flag': '🇳🇬', 'label': 'Нигерия'},
    {'code': '+250', 'digits': '250', 'flag': '🇷🇼', 'label': 'Руанда'},
    {'code': '+251', 'digits': '251', 'flag': '🇪🇹', 'label': 'Эфиопия'},
    {'code': '+254', 'digits': '254', 'flag': '🇰🇪', 'label': 'Кения'},
    {'code': '+255', 'digits': '255', 'flag': '🇹🇿', 'label': 'Танзания'},
    {'code': '+256', 'digits': '256', 'flag': '🇺🇬', 'label': 'Уганда'},
    {'code': '+260', 'digits': '260', 'flag': '🇿🇲', 'label': 'Замбия'},
    {'code': '+263', 'digits': '263', 'flag': '🇿🇼', 'label': 'Зимбабве'},
    {'code': '+351', 'digits': '351', 'flag': '🇵🇹', 'label': 'Португалия'},
    {'code': '+352', 'digits': '352', 'flag': '🇱🇺', 'label': 'Люксембург'},
    {'code': '+353', 'digits': '353', 'flag': '🇮🇪', 'label': 'Ирландия'},
    {'code': '+354', 'digits': '354', 'flag': '🇮🇸', 'label': 'Исландия'},
    {'code': '+355', 'digits': '355', 'flag': '🇦🇱', 'label': 'Албания'},
    {'code': '+356', 'digits': '356', 'flag': '🇲🇹', 'label': 'Мальта'},
    {'code': '+357', 'digits': '357', 'flag': '🇨🇾', 'label': 'Кипр'},
    {'code': '+358', 'digits': '358', 'flag': '🇫🇮', 'label': 'Финляндия'},
    {'code': '+359', 'digits': '359', 'flag': '🇧🇬', 'label': 'Болгария'},
    {'code': '+370', 'digits': '370', 'flag': '🇱🇹', 'label': 'Литва'},
    {'code': '+371', 'digits': '371', 'flag': '🇱🇻', 'label': 'Латвия'},
    {'code': '+372', 'digits': '372', 'flag': '🇪🇪', 'label': 'Эстония'},
    {'code': '+373', 'digits': '373', 'flag': '🇲🇩', 'label': 'Молдова'},
    {'code': '+374', 'digits': '374', 'flag': '🇦🇲', 'label': 'Армения'},
    {'code': '+375', 'digits': '375', 'flag': '🇧🇾', 'label': 'Беларусь'},
    {'code': '+376', 'digits': '376', 'flag': '🇦🇩', 'label': 'Андорра'},
    {'code': '+377', 'digits': '377', 'flag': '🇲🇨', 'label': 'Монако'},
    {'code': '+378', 'digits': '378', 'flag': '🇸🇲', 'label': 'Сан-Марино'},
    {'code': '+380', 'digits': '380', 'flag': '🇺🇦', 'label': 'Украина'},
    {'code': '+381', 'digits': '381', 'flag': '🇷🇸', 'label': 'Сербия'},
    {'code': '+382', 'digits': '382', 'flag': '🇲🇪', 'label': 'Черногория'},
    {'code': '+383', 'digits': '383', 'flag': '🇽🇰', 'label': 'Косово'},
    {'code': '+385', 'digits': '385', 'flag': '🇭🇷', 'label': 'Хорватия'},
    {'code': '+386', 'digits': '386', 'flag': '🇸🇮', 'label': 'Словения'},
    {'code': '+387', 'digits': '387', 'flag': '🇧🇦', 'label': 'Босния и Герцеговина'},
    {'code': '+389', 'digits': '389', 'flag': '🇲🇰', 'label': 'Северная Македония'},
    {'code': '+420', 'digits': '420', 'flag': '🇨🇿', 'label': 'Чехия'},
    {'code': '+421', 'digits': '421', 'flag': '🇸🇰', 'label': 'Словакия'},
    {'code': '+423', 'digits': '423', 'flag': '🇱🇮', 'label': 'Лихтенштейн'},
    {'code': '+852', 'digits': '852', 'flag': '🇭🇰', 'label': 'Гонконг'},
    {'code': '+853', 'digits': '853', 'flag': '🇲🇴', 'label': 'Макао'},
    {'code': '+855', 'digits': '855', 'flag': '🇰🇭', 'label': 'Камбоджа'},
    {'code': '+856', 'digits': '856', 'flag': '🇱🇦', 'label': 'Лаос'},
    {'code': '+880', 'digits': '880', 'flag': '🇧🇩', 'label': 'Бангладеш'},
    {'code': '+886', 'digits': '886', 'flag': '🇹🇼', 'label': 'Тайвань'},
    {'code': '+960', 'digits': '960', 'flag': '🇲🇻', 'label': 'Мальдивы'},
    {'code': '+961', 'digits': '961', 'flag': '🇱🇧', 'label': 'Ливан'},
    {'code': '+962', 'digits': '962', 'flag': '🇯🇴', 'label': 'Иордания'},
    {'code': '+963', 'digits': '963', 'flag': '🇸🇾', 'label': 'Сирия'},
    {'code': '+964', 'digits': '964', 'flag': '🇮🇶', 'label': 'Ирак'},
    {'code': '+965', 'digits': '965', 'flag': '🇰🇼', 'label': 'Кувейт'},
    {'code': '+966', 'digits': '966', 'flag': '🇸🇦', 'label': 'Саудовская Аравия'},
    {'code': '+967', 'digits': '967', 'flag': '🇾🇪', 'label': 'Йемен'},
    {'code': '+968', 'digits': '968', 'flag': '🇴🇲', 'label': 'Оман'},
    {'code': '+970', 'digits': '970', 'flag': '🇵🇸', 'label': 'Палестина'},
    {'code': '+971', 'digits': '971', 'flag': '🇦🇪', 'label': 'ОАЭ'},
    {'code': '+972', 'digits': '972', 'flag': '🇮🇱', 'label': 'Израиль'},
    {'code': '+973', 'digits': '973', 'flag': '🇧🇭', 'label': 'Бахрейн'},
    {'code': '+974', 'digits': '974', 'flag': '🇶🇦', 'label': 'Катар'},
    {'code': '+975', 'digits': '975', 'flag': '🇧🇹', 'label': 'Бутан'},
    {'code': '+976', 'digits': '976', 'flag': '🇲🇳', 'label': 'Монголия'},
    {'code': '+977', 'digits': '977', 'flag': '🇳🇵', 'label': 'Непал'},
    {'code': '+992', 'digits': '992', 'flag': '🇹🇯', 'label': 'Таджикистан'},
    {'code': '+993', 'digits': '993', 'flag': '🇹🇲', 'label': 'Туркменистан'},
    {'code': '+994', 'digits': '994', 'flag': '🇦🇿', 'label': 'Азербайджан'},
    {'code': '+995', 'digits': '995', 'flag': '🇬🇪', 'label': 'Грузия'},
    {'code': '+996', 'digits': '996', 'flag': '🇰🇬', 'label': 'Кыргызстан'},
    {'code': '+998', 'digits': '998', 'flag': '🇺🇿', 'label': 'Узбекистан'},
  ];

  Future<void> _pickCountryCode() async {
    final q = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: themeCtrl.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: themeCtrl.line, width: 0.5),
      ),
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx, setS) {
          final sheetText = themeCtrl.text;
          final sheetMuted = themeCtrl.muted;
          final sheetLine =
              themeCtrl.light ? Colors.black26 : Colors.white24;
          final f = q.text.trim().toLowerCase();
          final list = _countries.where((c) {
            if (f.isEmpty) return true;
            return '${c['label']}${c['code']}${c['digits']}'.toLowerCase().contains(f);
          }).toList();
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.7,
            child: Column(children: [
              const SizedBox(height: 10),
              Container(width: 40, height: 4, decoration: BoxDecoration(color: sheetLine, borderRadius: BorderRadius.circular(2))),
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  controller: q,
                  onChanged: (_) => setS(() {}),
                  style: TextStyle(color: sheetText),
                  decoration: InputDecoration(
                    hintText: 'Страна или код',
                    hintStyle: TextStyle(color: sheetMuted),
                    prefixIcon: Icon(Icons.search, color: sheetMuted),
                  ),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final c = list[i];
                    return ListTile(
                      title: Text('${c['flag']} ${c['label']}', style: TextStyle(color: sheetText)),
                      trailing: Text(c['code']!, style: TextStyle(color: sheetMuted)),
                      onTap: () {
                        setState(() {
                          _ccCode = c['code']!;
                          _ccDigits = c['digits']!;
                          _ccFlag = c['flag']!;
                          _ccLabel = c['label']!;
                        });
                        Navigator.pop(ctx);
                      },
                    );
                  },
                ),
              ),
            ]),
          );
        });
      },
    );
    q.dispose();
  }

  /// Национальный номер + выбранный код страны (выбор пользователя)
  String _canonicalizePhoneDigits(String raw) {
    var dig = raw.replaceAll(RegExp(r'[^\d]'), '');
    if (dig.isEmpty) return '';
    // если вставили полный номер с кодом страны — не дублируем
    if (dig.startsWith(_ccDigits) && dig.length > _ccDigits.length + 6) {
      return dig; // already has country digits
    }
    // Россия/Казахстан: 8XXXXXXXXXX → 7…
    if (_ccDigits == '7' && dig.length == 11 && dig.startsWith('8')) {
      dig = '7${dig.substring(1)}';
      return dig;
    }
    if (dig.startsWith(_ccDigits)) return dig;
    return '$_ccDigits$dig';
  }

  /// Synthetic email как на вебе: `цифры@phone.signal-line.local`
  List<String> _phoneAuthEmails(String raw) {
    final digitsRaw = raw.replaceAll(RegExp(r'[^\d]'), '');
    final canon = _canonicalizePhoneDigits(raw);
    if (canon.length < 10) return const [];
    final variants = <String>{
      canon,
      if (digitsRaw.isNotEmpty) digitsRaw,
      if (canon.length == 11 && canon.startsWith('7')) '8${canon.substring(1)}',
      if (digitsRaw.length == 11 && digitsRaw.startsWith('7'))
        '8${digitsRaw.substring(1)}',
    };
    return variants
        .map((d) => '$d@phone.signal-line.local')
        .toList();
  }

  String? _resolveLoginEmail() {
    final email = emailC.text.trim().toLowerCase();
    final phone = phoneC.text.trim();
    if (email.isNotEmpty) return email;
    if (phone.isNotEmpty) {
      final list = _phoneAuthEmails(phone);
      if (list.isEmpty) return null;
      return list.first;
    }
    return null;
  }

  /// Кандидаты для входа — те же варианты, что перебирает веб
  List<String> _loginEmailCandidates() {
    final email = emailC.text.trim().toLowerCase();
    final phone = phoneC.text.trim();
    final out = <String>{};
    if (email.isNotEmpty) out.add(email);
    if (phone.isNotEmpty) out.addAll(_phoneAuthEmails(phone));
    return out.toList();
  }

  @override
  void initState() {
    super.initState();
    emailC.addListener(_onContactChanged);
    phoneC.addListener(_onContactChanged);
    _logoCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..forward();
    _cardCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    )..forward();
    _blobCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat(reverse: true);
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    emailC.removeListener(_onContactChanged);
    phoneC.removeListener(_onContactChanged);
    _logoCtrl.dispose();
    _cardCtrl.dispose();
    _blobCtrl.dispose();
    _pulseCtrl.dispose();
    _shimmerCtrl.dispose();
    emailC.dispose();
    phoneC.dispose();
    passC.dispose();
    nameC.dispose();
    userC.dispose();
    super.dispose();
  }

  void _switchMode(bool login) {
    setState(() {
      isLogin = login;
      regStep = 0;
      acceptedTerms = false;
      error = null;
      emailC.clear();
      phoneC.clear();
    });
    _cardCtrl
      ..reset()
      ..forward();
  }

  void _openLegal(String kind) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SLineLegalDocScreen(kind: kind),
      ),
    );
  }


  Future<void> submit() async {
    setState(() {
      loading = true;
      error = null;
    });
    // true — не отпускать LoginScreen, если аккаунт создан, а профиль нет
    var keepLoginOpen = false;
    try {
      // Неверные дата/время на телефоне ломают Firebase Auth
      final now = DateTime.now();
      if (now.year < 2024 || now.year > 2035) {
        setState(() => error =
            'Смените дату или время на телефоне, чтобы приложение работало');
        return;
      }
      final pass = passC.text.trim();
      final loginEmail = _resolveLoginEmail();
      final phoneRaw = phoneC.text.trim();
      final phoneDigits = phoneRaw.isEmpty
          ? ''
          : _canonicalizePhoneDigits(phoneRaw);
      final displayEmail = emailC.text.trim().toLowerCase();

      if (isLogin) {
        final candidates = _loginEmailCandidates();
        if (candidates.isEmpty) {
          setState(() => error = 'Введите email или номер телефона');
          return;
        }
        if (pass.isEmpty) {
          setState(() => error = 'Введите пароль');
          return;
        }
        if (pass.length < 6) {
          setState(() => error = 'Пароль не менее 6 символов');
          return;
        }
        // Как на вебе: пробуем все варианты email (7…/8… @phone.signal-line.local)
        // Держим LoginScreen, пока не решим: код или MainShell
        // (иначе AuthGate на долю секунды открывает чаты)
        SLineAuthLock.holdLogin.value = true;
        SLineAuthLock.pendingCode.value = false;
        Object? lastErr;
        var signedIn = false;
        try {
          for (final em in candidates) {
            try {
              final _cred = await FirebaseAuth.instance
                  .signInWithEmailAndPassword(email: em, password: pass);
              if (_cred.user != null) {
                signedIn = true;
                break;
              }
            } catch (e) {
              lastErr = e;
            }
          }
          if (!signedIn) {
            SLineAuthLock.holdLogin.value = false;
            if (lastErr != null) throw lastErr;
            throw Exception('Неверный логин или пароль');
          }
          final u = FirebaseAuth.instance.currentUser;
          if (u == null) {
            SLineAuthLock.holdLogin.value = false;
            throw Exception('Неверный логин или пароль');
          }
          // Сначала решаем, нужен ли код, и СРАЗУ отпускаем LoginScreen.
          // Вход по номеру: всегда код (Telegram / SLine / PIN / ключ).
          final phoneLogin =
              phoneC.text.trim().isNotEmpty && emailC.text.trim().isEmpty;
          final needCode = SLineAuthLock.skipAuthConfirmations
              ? false
              : phoneLogin || await slNeedSLineCode(u.uid);
          if (needCode) {
            SLineAuthLock.pendingCode.value = true;
            SLineAuthLock.holdLogin.value = false; // → SLineCodeGate
            unawaited(slSetAwaitingLoginCode(u.uid, true));
          } else {
            SLineAuthLock.pendingCode.value = false;
            SLineAuthLock.holdLogin.value = false; // → MainShell (чаты)
            // Сбрасываем старый флаг «ждём код», иначе он всплывёт
            // при следующем запуске/входе.
            unawaited(slSetAwaitingLoginCode(u.uid, false));
          }
          // Дальше — фоновая подготовка. Она больше не задерживает переход
          // в список чатов: AuthGate уже показал MainShell.
          try {
            final loginUsed = (u.email ?? candidates.first).toString();
            String label = loginUsed;
            try {
              final pr = await loadProfile(u.uid)
                  .timeout(const Duration(seconds: 8));
              if (pr != null) {
                label = pr.username.isNotEmpty
                    ? '@${pr.username}'
                    : pr.displayName;
              }
            } catch (_) {}
            await SLineAccounts.upsert(
              uid: u.uid,
              login: loginUsed,
              password: pass,
              label: label,
            );
          } catch (_) {}
          try {
            await ensureAccountActivated(u.uid);
          } catch (_) {}
          try {
            await slTouchUserSession(u.uid, announceLogin: false);
          } catch (_) {}
          try {
            await ensureWebProfile(u);
          } catch (_) {}
          if (!needCode) {
            try {
              await ensureSLineSystemChat(u.uid);
            } catch (_) {}
          }
        } catch (e) {
          SLineAuthLock.holdLogin.value = false;
          SLineAuthLock.pendingCode.value = false;
          rethrow;
        }
      } else {
        // Пока создаётся аккаунт, AuthGate не должен показывать чаты.
        SLineAuthLock.holdLogin.value = true;
        SLineAuthLock.pendingCode.value = false;
        if (!acceptedTerms) {
          setState(() =>
              error = 'Примите Пользовательское соглашение и Политику конфиденциальности');
          return;
        }
        if (regStep == 0) {
          if (loginEmail == null || loginEmail.isEmpty) {
            setState(() => error = 'Введите email или номер телефона');
            return;
          }
          if (displayEmail.isNotEmpty && !displayEmail.contains('@')) {
            setState(() => error = 'Введите корректный email');
            return;
          }
          if (phoneRaw.isNotEmpty && phoneDigits.length < 10) {
            setState(() => error = 'Введите корректный номер телефона');
            return;
          }
          if (pass.length < 6) {
            setState(() => error = 'Пароль не менее 6 символов');
            return;
          }
          setState(() {
            regStep = 1;
            loading = false;
            error = null;
          });
          _cardCtrl
            ..reset()
            ..forward();
          return;
        }
        final name = nameC.text.trim();
        final username = userC.text
            .trim()
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9_]'), '');
        if (name.isEmpty) {
          setState(() => error = 'Как вас зовут?');
          return;
        }
        if (username.length < 3) {
          setState(() => error = 'Username от 3 символов (a-z, 0-9, _)');
          return;
        }
        if (loginEmail == null || loginEmail.isEmpty) {
          setState(() => error = 'Введите email или номер телефона');
          return;
        }
        // Нельзя занять уже существующий username
        try {
          final taken = await isUsernameTaken(username);
          if (taken) {
            setState(() => error = 'Username @$username уже занят');
            return;
          }
        } catch (_) {}
        // Тот же synthetic email, что на вебе: N@phone.signal-line.local
        final cred = await FirebaseAuth.instance
            .createUserWithEmailAndPassword(email: loginEmail, password: pass);
        final newUser = FirebaseAuth.instance.currentUser;
        if (newUser != null) {
          // Код на email при регистрации по почте
          try {
            String? realMail;
            if (displayEmail.isNotEmpty &&
                displayEmail.contains('@') &&
                !isSyntheticPhoneEmail(displayEmail)) {
              realMail = displayEmail;
            } else if (loginEmail != null &&
                loginEmail.contains('@') &&
                !isSyntheticPhoneEmail(loginEmail)) {
              realMail = loginEmail.trim().toLowerCase();
            }
            if (realMail != null && !SLineAuthLock.skipAuthConfirmations) {
              final regCode = generateLoginCode();
              try {
                await FirebaseDatabase.instance
                    .ref('email_bind_codes/${newUser.uid}')
                    .set({
                  'email': realMail,
                  'code': regCode,
                  'purpose': 'register',
                  'expires': DateTime.now()
                      .add(const Duration(minutes: 15))
                      .millisecondsSinceEpoch,
                });
              } catch (_) {}
              final mailErr = await slSendLoginEmailCode(realMail, regCode);
              if (mounted) {
                final entered = await showDialog<String>(
                  context: context,
                  barrierDismissible: false,
                  builder: (ctx) {
                    final c = TextEditingController();
                    return AlertDialog(
                      title: const Text('Код с email'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            mailErr == null
                                ? 'Мы отправили код на $realMail. Введите его для подтверждения.'
                                : 'Не удалось отправить письмо ($mailErr). Если письмо не пришло — проверьте Resend / домен. Можно пропустить и сохранить резервные коды.',
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: c,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Код из письма',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, ''),
                          child: const Text('Пропустить'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, c.text.trim()),
                          child: const Text('Подтвердить'),
                        ),
                      ],
                    );
                  },
                );
                if (entered != null && entered.isNotEmpty) {
                  var ok = entered == regCode;
                  if (!ok) {
                    try {
                      final s = await FirebaseDatabase.instance
                          .ref('email_bind_codes/${newUser.uid}')
                          .get();
                      if (s.exists && s.value is Map) {
                        final m = Map<String, dynamic>.from(s.value as Map);
                        ok = (m['code'] ?? '').toString() == entered;
                      }
                    } catch (_) {}
                  }
                  if (!ok && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text('Неверный код email — продолжаем')),
                    );
                  } else if (ok) {
                    try {
                      await profilesRef().child(newUser.uid).update({
                        'email': realMail,
                        'email_bound': true,
                        'email_verified_at':
                            DateTime.now().millisecondsSinceEpoch,
                      });
                    } catch (_) {}
                  }
                }
              }
            }
          } catch (_) {}
          // Резервные коды сохраняем в фоне и НЕ показываем блокирующий
          // диалог: после регистрации сразу открываем чаты.
          try {
            final codes = generateRecoveryCodes();
            unawaited(() async {
              try {
                await saveRecoveryCodes(newUser.uid, codes);
              } catch (_) {}
            }());
          } catch (_) {}
          try {
            await SLineAccounts.upsert(
              uid: newUser.uid,
              login: loginEmail ?? newUser.email ?? '',
              password: pass,
              label: username.isNotEmpty ? '@$username' : name,
            );
          } catch (_) {}
        }
        unawaited(() async {
          try {
            await cred.user!.updateDisplayName(name);
          } catch (_) {}
        }());
        final colors = [
          '#4C7CF3',
          '#6D5DF6',
          '#14B8A6',
          '#F59E0B',
          '#EC4899',
          '#8B5CF6'
        ];
        final color = colors[name.hashCode.abs() % colors.length];
        final canonPhone = phoneDigits.isNotEmpty
            ? _canonicalizePhoneDigits(phoneDigits)
            : '';
        try {
          await profilesRef().child(cred.user!.uid).set({
            'id': cred.user!.uid,
            // В профиле как на вебе: synthetic email при регистрации по телефону
            'email': displayEmail.isNotEmpty ? displayEmail : loginEmail,
            if (canonPhone.isNotEmpty) 'phone': '+$canonPhone',
            'first_name': name,
            'last_name': '',
            'username': username,
            'color': color,
            'bio': '',
            'created_at': DateTime.now().toIso8601String(),
          });
        } catch (e) {
          // Профиль не записался — не оставляем «полуаккаунт» и не
          // открываем чаты: удаляем только что созданный auth-аккаунт
          // (или хотя бы выходим), чтобы регистрацию можно было
          // повторить и увидеть причину.
          keepLoginOpen = true;
          try {
            final u = cred.user;
            if (u != null) {
              await u.delete().timeout(const Duration(seconds: 8));
            }
          } catch (_) {
            try {
              await FirebaseAuth.instance
                  .signOut()
                  .timeout(const Duration(seconds: 8));
            } catch (_) {}
          }
          if (mounted) {
            final msg = permissionHelp(e);
            setState(() => error = msg.isEmpty
                ? 'Не удалось сохранить профиль. Проверьте интернет и попробуйте снова.'
                : msg);
          }
          return;
        }
        // Профиль создан.
        final uid = cred.user!.uid;
        // Активация нового аккаунта (verified_users) — только по доверенному
        // подтверждению: ссылка из письма Firebase или привязка Telegram (Worker).
        var activated = false;
        try {
          activated = await ensureAccountActivated(uid);
        } catch (_) {}
        final regEmail =
            (FirebaseAuth.instance.currentUser?.email ?? '').trim();
        final isEmailAccount = regEmail.isNotEmpty &&
            regEmail.contains('@') &&
            !isSyntheticPhoneEmail(regEmail);
        final needEmailVerify = !activated && isEmailAccount;
        // Telegram-подтверждение номера (не подтверждение входа) — нужно для
        // телефонных аккаунтов: это доверенный сигнал активации.
        final needTelegramConfirm =
            !activated && canonPhone.isNotEmpty && !isEmailAccount;
        if (needEmailVerify) {
          try {
            await FirebaseAuth.instance.currentUser
                ?.sendEmailVerification()
                .timeout(const Duration(seconds: 12));
          } catch (_) {}
          if (mounted) {
            try {
              final verified = await showDialog<bool>(
                context: context,
                barrierDismissible: false,
                builder: (_) => SLineEmailVerifyDialog(
                  uid: uid,
                  email: regEmail,
                ),
              );
              if (verified == true) activated = true;
            } catch (_) {}
          }
        }
        if (needTelegramConfirm && mounted) {
          try {
            final linked = await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (_) => SLineTelegramConfirmDialog(
                uid: uid,
                phone: '+$canonPhone',
              ),
            );
            if (linked == true) {
              try {
                await ensureAccountActivated(uid);
              } catch (_) {}
              try {
                await profilesRef().child(uid).update({
                  'phone_verified': true,
                  'telegram_linked': true,
                  'registration_confirmed': true,
                  'registration_confirmed_at':
                      DateTime.now().millisecondsSinceEpoch,
                });
              } catch (_) {}
              try {
                await FirebaseDatabase.instance
                    .ref('sessions/$uid/registration_confirmed')
                    .set(true);
              } catch (_) {}
            }
          } catch (_) {}
        }
        // Отпускаем LoginScreen → MainShell.
        SLineAuthLock.pendingCode.value = false;
        SLineAuthLock.holdLogin.value = false; // → MainShell
        // Служебный чат SLine (после активации, чтобы запись прошла)
        try {
          await ensureSLineSystemChat(uid);
          await sendSLineSystemMessage(
            uid,
            'Добро пожаловать в SLine, @$username!\n\n'
            'Сюда будут приходить коды подтверждения и уведомления о входе с новых устройств. '
            'Этот чат можно удалить в любой момент.',
          );
        } catch (_) {}
      }
    } on FirebaseAuthException catch (e) {
      final now = DateTime.now();
      if (now.year < 2024 || now.year > 2035) {
        setState(() => error =
            'Смените дату или время на телефоне, чтобы приложение работало');
      } else {
        final map = {
          'email-already-in-use': 'Этот email уже зарегистрирован',
          'weak-password': 'Слишком простой пароль',
          'invalid-email': 'Некорректный email',
          'user-not-found': 'Аккаунт не найден',
          'wrong-password': 'Неверный пароль',
          'invalid-credential': 'Неверный email, номер или пароль',
          'too-many-requests': 'Слишком много попыток, подождите',
          'network-request-failed':
              'Нет сети. Если дата на телефоне неверная — исправьте её.',
        };
        setState(() => error = map[e.code] ?? e.message ?? e.code);
      }
    } catch (e) {
      setState(() => error = permissionHelp(e));
    } finally {
      // Регистрация больше не держит LoginScreen ради кода входа,
      // кроме случая, когда auth-аккаунт создан, а профиль — нет.
      if (!keepLoginOpen) {
        SLineAuthLock.holdLogin.value = false;
      }
      if (mounted) setState(() => loading = false);
    }
  }

  InputDecoration _fieldDeco({
    required String label,
    required IconData icon,
    String? prefix,
    Widget? suffix,
  }) {
    return InputDecoration(
      labelText: label,
      prefixText: prefix,
      prefixIcon: Icon(icon, size: 20, color: SLineColors.accentA),
      suffixIcon: suffix,
      filled: true,
      fillColor: const Color(0xFFF1F5F9),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: Colors.black.withValues(alpha: 0.04)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: SLineColors.accentA, width: 1.6),
      ),
      labelStyle: TextStyle(
          color: Colors.black.withValues(alpha: 0.42), fontSize: 14),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    SLineColors.accentB,
                    Color(0xFF1E88E5),
                    SLineColors.accentA,
                    Color(0xFF1976D2),
                  ],
                ),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _blobCtrl,
            builder: (_, __) {
              final t = _blobCtrl.value;
              return Stack(children: [
                Positioned(
                  top: -90 + 20 * t,
                  right: -70,
                  child: _AuthBlob(
                    size: 260,
                    color: Colors.white.withValues(alpha: 0.10 + 0.05 * t),
                  ),
                ),
                Positioned(
                  bottom: -60 + 16 * (1 - t),
                  left: -50,
                  child: _AuthBlob(
                    size: 220,
                    color: const Color(0xFF93C5FD)
                        .withValues(alpha: 0.18 + 0.08 * t),
                  ),
                ),
                Positioned(
                  top: size.height * 0.4,
                  right: -30 + 12 * t,
                  child: _AuthBlob(
                    size: 140,
                    color: Colors.white.withValues(alpha: 0.07 + 0.04 * t),
                  ),
                ),
              ]);
            },
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + bottomInset * 0.2),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FadeTransition(
                        opacity: CurvedAnimation(
                            parent: _logoCtrl, curve: Curves.easeOut),
                        child: ScaleTransition(
                          scale: Tween(begin: 0.6, end: 1.0).animate(
                            CurvedAnimation(
                              parent: _logoCtrl,
                              curve: Curves.elasticOut,
                            ),
                          ),
                          child: Column(
                            children: [
                              AnimatedBuilder(
                                animation: _pulseCtrl,
                                builder: (_, child) {
                                  final p = _pulseCtrl.value;
                                  return Container(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.white
                                              .withValues(alpha: 0.28 + 0.18 * p),
                                          blurRadius: 30 + 16 * p,
                                          spreadRadius: 2 + 5 * p,
                                        ),
                                      ],
                                    ),
                                    child: child,
                                  );
                                },
                                child: Container(
                                  width: 104,
                                  height: 104,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white
                                          .withValues(alpha: 0.4),
                                      width: 3,
                                    ),
                                  ),
                                  child: ClipOval(
                                    child: Image.asset(
                                      'assets/icon/app_icon.png',
                                      width: 104,
                                      height: 104,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) =>
                                          const _SLineLogoMark(size: 104),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              const Text(
                                'SLine',
                                style: TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.6,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Мессенджер с E2EE',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white.withValues(alpha: 0.85),
                                ),
                              ),
                              const SizedBox(height: 10),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 360),
                                child: Text(
                                  isLogin
                                      ? 'С возвращением'
                                      : (regStep == 0
                                          ? 'Создайте аккаунт'
                                          : 'Как вас зовут?'),
                                  key: ValueKey('h-$isLogin-$regStep'),
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: Colors.white.withValues(alpha: 0.7),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),
                      FadeTransition(
                        opacity: CurvedAnimation(
                            parent: _cardCtrl, curve: Curves.easeOut),
                        child: SlideTransition(
                          position: Tween(
                            begin: const Offset(0, 0.12),
                            end: Offset.zero,
                          ).animate(CurvedAnimation(
                              parent: _cardCtrl, curve: Curves.easeOutCubic)),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(28),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.2),
                                  blurRadius: 40,
                                  offset: const Offset(0, 16),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                    if (isLogin || regStep == 0)
                                      Container(
                                        padding: const EdgeInsets.all(4),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF1F5F9),
                                          borderRadius:
                                              BorderRadius.circular(14),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: _AuthTab(
                                                label: 'Вход',
                                                active: isLogin,
                                                onTap: () => _switchMode(true),
                                              ),
                                            ),
                                            Expanded(
                                              child: _AuthTab(
                                                label: 'Регистрация',
                                                active: !isLogin,
                                                onTap: () =>
                                                    _switchMode(false),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    if (!isLogin) ...[
                                      const SizedBox(height: 18),
                                      Row(
                                        children: [
                                          _RegDot(
                                              active: true, done: regStep > 0),
                                          Expanded(
                                            child: Container(
                                              height: 2,
                                              color: regStep > 0
                                                  ? SLineColors.accentA
                                                  : Colors.black12,
                                            ),
                                          ),
                                          _RegDot(
                                              active: regStep >= 1,
                                              done: false),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            'Аккаунт',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: regStep == 0
                                                  ? SLineColors.accentA
                                                  : Colors.black38,
                                            ),
                                          ),
                                          Text(
                                            'Профиль',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: regStep == 1
                                                  ? SLineColors.accentA
                                                  : Colors.black38,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                    const SizedBox(height: 20),
                                    AnimatedSwitcher(
                                      duration:
                                          const Duration(milliseconds: 320),
                                      switchInCurve: Curves.easeOut,
                                      switchOutCurve: Curves.easeIn,
                                      transitionBuilder: (child, anim) =>
                                          FadeTransition(
                                        opacity: anim,
                                        child: SlideTransition(
                                          position: Tween(
                                            begin: const Offset(0.04, 0),
                                            end: Offset.zero,
                                          ).animate(anim),
                                          child: child,
                                        ),
                                      ),
                                      child: isLogin || regStep == 0
                                          ? Column(
                                              key: const ValueKey('step0'),
                                              children: [
                                                AnimatedSize(
                                                  duration: const Duration(
                                                      milliseconds: 280),
                                                  curve: Curves.easeOutCubic,
                                                  alignment: Alignment.topCenter,
                                                  child: _showEmail
                                                      ? Padding(
                                                          padding:
                                                              EdgeInsets.only(
                                                            bottom: _showPhone
                                                                ? 12
                                                                : 0,
                                                          ),
                                                          child: TextField(
                                                            controller: emailC,
                                                            keyboardType:
                                                                TextInputType
                                                                    .emailAddress,
                                                            textInputAction:
                                                                TextInputAction
                                                                    .next,
                                                            decoration:
                                                                _fieldDeco(
                                                              label: 'Email / username',
                                                              icon: Icons
                                                                  .mail_outline_rounded,
                                                            ),
                                                          ),
                                                        )
                                                      : const SizedBox
                                                          .shrink(),
                                                ),
                                                AnimatedSize(
                                                  duration: const Duration(
                                                      milliseconds: 280),
                                                  curve: Curves.easeOutCubic,
                                                  alignment: Alignment.topCenter,
                                                  child: _showPhone
                                                      ? Padding(
                                                          padding:
                                                              const EdgeInsets
                                                                  .only(
                                                                  bottom: 12),
                                                          child: Row(
                                                          children: [
                                                            InkWell(
                                                              onTap: _pickCountryCode,
                                                              borderRadius: BorderRadius.circular(14),
                                                              child: Container(
                                                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                                                                decoration: BoxDecoration(
                                                                  borderRadius: BorderRadius.circular(16),
                                                                  border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
                                                                  color: SLineColors.lInput,
                                                                ),
                                                                child: Text(
                                                                  '$_ccFlag $_ccCode',
                                                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Colors.black87),
                                                                ),
                                                              ),
                                                            ),
                                                            const SizedBox(width: 8),
                                                            Expanded(
                                                              child: TextField(
                                                                controller: phoneC,
                                                                keyboardType: TextInputType.phone,
                                                                textInputAction: TextInputAction.next,
                                                                decoration: _fieldDeco(
                                                                  label: 'Номер телефона',
                                                                  icon: Icons.phone_outlined,
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                        )
                                                      : const SizedBox
                                                          .shrink(),
                                                ),
                                                if (_showEmail && _showPhone)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                            bottom: 10),
                                                    child: Text(
                                                      'Email или номер целиком. Код страны (+7) не подставляется',
                                                      style: TextStyle(
                                                        fontSize: 11.5,
                                                        color: Colors.black
                                                            .withValues(
                                                                alpha: 0.38),
                                                      ),
                                                    ),
                                                  ),
                                                TextField(
                                                  controller: passC,
                                                  obscureText: obscure,
                                                  textInputAction: isLogin
                                                      ? TextInputAction.done
                                                      : TextInputAction.next,
                                                  onSubmitted: (_) {
                                                    if (isLogin) submit();
                                                  },
                                                  decoration: _fieldDeco(
                                                    label: 'Пароль',
                                                    icon: Icons
                                                        .lock_outline_rounded,
                                                    suffix: IconButton(
                                                      icon: Icon(
                                                        obscure
                                                            ? Icons
                                                                .visibility_outlined
                                                            : Icons
                                                                .visibility_off_outlined,
                                                        size: 20,
                                                        color: Colors.black45,
                                                      ),
                                                      onPressed: () =>
                                                          setState(() =>
                                                              obscure =
                                                                  !obscure),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            )
                                          : Column(
                                              key: const ValueKey('step1'),
                                              children: [
                                                TextField(
                                                  controller: nameC,
                                                  textCapitalization:
                                                      TextCapitalization
                                                          .words,
                                                  textInputAction:
                                                      TextInputAction.next,
                                                  decoration: _fieldDeco(
                                                    label: 'Ваше имя',
                                                    icon:
                                                        Icons.badge_outlined,
                                                  ),
                                                ),
                                                const SizedBox(height: 12),
                                                TextField(
                                                  controller: userC,
                                                  textInputAction:
                                                      TextInputAction.done,
                                                  onSubmitted: (_) => submit(),
                                                  decoration: _fieldDeco(
                                                    label: 'Username',
                                                    icon: Icons
                                                        .alternate_email_rounded,
                                                    prefix: '@',
                                                  ),
                                                ),
                                                const SizedBox(height: 8),
                                                Text(
                                                  'Так вас будут находить в SLine',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: Colors.black
                                                        .withValues(
                                                            alpha: 0.4),
                                                  ),
                                                ),
                                              ],
                                            ),
                                    ),
                                    if (error != null) ...[
                                      const SizedBox(height: 14),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFEE2E2),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(Icons.error_outline,
                                                size: 18,
                                                color: Color(0xFFDC2626)),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                error!,
                                                style: const TextStyle(
                                                  color: Color(0xFFB91C1C),
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                    if (!isLogin) ...[
                                      const SizedBox(height: 16),
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: Checkbox(
                                              value: acceptedTerms,
                                              activeColor:
                                                  SLineColors.accentA,
                                              materialTapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onChanged: loading
                                                  ? null
                                                  : (v) => setState(() =>
                                                      acceptedTerms =
                                                          v ?? false),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Wrap(
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                Text(
                                                  'Я принимаю ',
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    height: 1.35,
                                                    color: Colors.black
                                                        .withValues(
                                                            alpha: 0.65),
                                                  ),
                                                ),
                                                GestureDetector(
                                                  onTap: () =>
                                                      _openLegal('terms'),
                                                  child: const Text(
                                                    'Пользовательское соглашение',
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      height: 1.35,
                                                      color: SLineColors.accentA,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      decoration: TextDecoration
                                                          .underline,
                                                    ),
                                                  ),
                                                ),
                                                Text(
                                                  ' и ',
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    height: 1.35,
                                                    color: Colors.black
                                                        .withValues(
                                                            alpha: 0.65),
                                                  ),
                                                ),
                                                GestureDetector(
                                                  onTap: () =>
                                                      _openLegal('privacy'),
                                                  child: const Text(
                                                    'Политику конфиденциальности',
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      height: 1.35,
                                                      color: SLineColors.accentA,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      decoration: TextDecoration
                                                          .underline,
                                                    ),
                                                  ),
                                                ),
                                                Text(
                                                  ' и даю согласие на обработку персональных данных.',
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    height: 1.35,
                                                    color: Colors.black
                                                        .withValues(
                                                            alpha: 0.65),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                    const SizedBox(height: 22),
                                    SizedBox(
                                      height: 52,
                                      child: Opacity(
                                        opacity: (!isLogin &&
                                                !acceptedTerms &&
                                                !loading)
                                            ? 0.45
                                            : 1,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(16),
                                            gradient: LinearGradient(
                                              colors: [
                                                SLineColors.accentB,
                                                SLineColors.accentA,
                                              ],
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: SLineColors.accentA
                                                    .withValues(alpha: 0.4),
                                                blurRadius: 16,
                                                offset: const Offset(0, 8),
                                              ),
                                            ],
                                          ),
                                          child: Material(
                                            color: Colors.transparent,
                                            child: InkWell(
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              onTap: loading ||
                                                      (!isLogin &&
                                                          !acceptedTerms)
                                                  ? null
                                                  : submit,
                                              child: Center(
                                                child: loading
                                                    ? const SizedBox(
                                                        width: 24,
                                                        height: 24,
                                                        child:
                                                            CircularProgressIndicator(
                                                          strokeWidth: 2.4,
                                                          color: Colors.white,
                                                        ),
                                                      )
                                                    : Text(
                                                        isLogin
                                                            ? 'Войти'
                                                            : (regStep == 0
                                                                ? 'Продолжить'
                                                                : 'Создать аккаунт'),
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontSize: 16,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          letterSpacing: 0.2,
                                                        ),
                                                      ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (!isLogin && regStep == 1) ...[
                                      const SizedBox(height: 12),
                                      TextButton(
                                        onPressed: loading
                                            ? null
                                            : () => setState(() {
                                                  regStep = 0;
                                                  error = null;
                                                }),
                                        child: Text(
                                          '← Назад',
                                          style: TextStyle(
                                            color: Colors.black
                                                .withValues(alpha: 0.5),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 8),
                                    Text(
                                      'Безопасный мессенджер с E2EE',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: Colors.black
                                            .withValues(alpha: 0.32),
                                        fontWeight: FontWeight.w500,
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
              ),
            ),
          ),
        ],
      ),
    );
  }
}


/// Политика конфиденциальности и Пользовательское соглашение SLine
class SLineLegalDocScreen extends StatelessWidget {
  /// 'privacy' | 'terms'
  final String kind;
  const SLineLegalDocScreen({super.key, required this.kind});

  static const operatorName = 'Дмитрий Близнюк';
  static const operatorEmail = 'dimasik.228.dima.super@gmail.com';
  static const appName = 'SLine';
  static const updated = '24 сентября 2026 г.';

  bool get isPrivacy => kind == 'privacy';

  String get title =>
      isPrivacy ? 'Политика конфиденциальности' : 'Пользовательское соглашение';

  List<String> get body {
    if (isPrivacy) {
      return [
        'Дата обновления: $updated',
        '',
        '1. Оператор',
        'Оператором сервиса $appName и персональных данных является $operatorName.',
        'Контакт для вопросов по персональным данным: $operatorEmail',
        '',
        '2. Какие данные мы обрабатываем',
        '• Данные аккаунта: адрес электронной почты, имя, username, аватар, краткое описание профиля (bio), цвет профиля.',
        '• Данные переписки: сообщения, файлы, фото, видео, голосовые, видеокружки, стикеры, реакции, подарки, которые вы отправляете или получаете.',
        '• Технические данные: идентификатор пользователя (UID), токены push-уведомлений (FCM/OneSignal), сведения об устройстве в объёме, необходимом для работы приложения, данные о сессии и статусе «в сети».',
        '• Контакты: при вашем разрешении — номера из телефонной книги для поиска знакомых в $appName (сопоставление только с уже зарегистрированными пользователями).',
        '• Медиа и файлы: загруженные вами изображения, видео, аудио и документы, в том числе через облачное хранилище / прокси, используемые сервисом.',
        '• Платёжные/игровые условные единицы (SCoin) и сведения о подарках — если вы пользуетесь этими функциями.',
        '',
        '3. Цели обработки',
        '• создание и обслуживание аккаунта;',
        '• обмен сообщениями, звонками и медиа;',
        '• доставка уведомлений;',
        '• безопасность, предотвращение злоупотреблений и восстановление доступа;',
        '• улучшение работы сервиса и поддержка пользователей;',
        '• исполнение требований законодательства.',
        '',
        '4. Правовые основания',
        'Обработка осуществляется на основании вашего согласия (чекбокс при регистрации), исполнения договора (Пользовательского соглашения) и законных интересов оператора в обеспечении безопасности сервиса.',
        '',
        '5. Шифрование (E2EE)',
        '$appName использует сквозное шифрование (E2EE) для защиты содержимого личных переписок на устройствах пользователей. Оператор не ставит целью читать текст ваших личных сообщений. При этом технические метаданные (например, факт отправки, идентификаторы участников, время) могут обрабатываться для доставки сообщений, уведомлений и безопасности.',
        '',
        '6. Где хранятся данные и кому передаются',
        'Для работы сервиса используются сторонние инфраструктуры, в частности:',
        '• Firebase (аутентификация, база данных в реальном времени, push);',
        '• сервисы push-уведомлений (в т.ч. OneSignal — при подключении);',
        '• облачное хранение и/или прокси для медиафайлов (в т.ч. через Cloudflare Workers / объектное хранилище).',
        'Передача данных таким провайдерам ограничена целями работы $appName. Мы не продаём ваши персональные данные.',
        '',
        '7. Срок хранения',
        'Данные аккаунта и переписки хранятся, пока аккаунт активен, либо до удаления вами / по запросу, либо в сроки, необходимые для безопасности и исполнения закона. Истории и временный контент могут удаляться по истечении срока жизни, заданного в приложении.',
        '',
        '8. Ваши права',
        'Вы можете запросить доступ, уточнение, удаление данных или отзыв согласия, написав на $operatorEmail. Удаление аккаунта может быть доступно в настройках приложения; после удаления часть технических логов может храниться ограниченное время для безопасности.',
        '',
        '9. Дети',
        'Сервис не предназначен для лиц младше 16 лет (или иного возраста, установленного законом вашей страны). Если вам нет этого возраста, не регистрируйтесь без согласия законного представителя.',
        '',
        '10. Изменения',
        'Мы можем обновлять эту Политику. Актуальная версия всегда доступна в приложении. Продолжение использования после обновления означает согласие с новой редакцией, если иное не требуется законом.',
        '',
        '11. Контакты',
        'По всем вопросам: $operatorEmail',
        'Оператор: $operatorName',
      ];
    }
    return [
      'Дата обновления: $updated',
      '',
      '1. Общие положения',
      'Настоящее Пользовательское соглашение (далее — Соглашение) регулирует использование мобильного и веб-приложения $appName (далее — Сервис). Регистрируясь или используя Сервис, вы подтверждаете, что прочитали и приняли условия Соглашения и Политики конфиденциальности.',
      'Оператор Сервиса: $operatorName, контакт: $operatorEmail.',
      '',
      '2. Описание сервиса',
      '$appName — мессенджер для обмена сообщениями, медиа, звонков, историй, каналов и групп, с функциями шифрования (E2EE), уведомлений и связанных возможностей, описанных в интерфейсе.',
      '',
      '3. Аккаунт',
      'Вы обязуетесь указывать достоверные данные, сохранять пароль в тайне и не передавать доступ третьим лицам. Запрещается создавать аккаунты автоматизированно, выдавать себя за другого человека или организацию без права на это.',
      '',
      '4. Правила использования',
      'Запрещается:',
      '• распространять незаконный, вредоносный, мошеннический контент;',
      '• преследовать, угрожать, оскорблять пользователей;',
      '• взламывать, сканировать уязвимости, нарушать работу Сервиса;',
      '• распространять вредоносное ПО, спам, фишинг;',
      '• нарушать права интеллектуальной собственности и частной жизни других лиц;',
      '• использовать Сервис способами, прямо запрещёнными законом.',
      'Оператор вправе ограничить доступ, удалить контент или аккаунт при нарушении правил.',
      '',
      '5. Контент пользователей',
      'Вы несёте ответственность за контент, который отправляете. Отправляя контент, вы подтверждаете, что имеете на это права. Оператор может удалять контент, нарушающий Соглашение или закон.',
      '',
      '6. Интеллектуальная собственность',
      'Название $appName, дизайн, логотипы и программный код Сервиса принадлежат оператору или правообладателям. Запрещается копировать, модифицировать и распространять Сервис без разрешения, кроме случаев, прямо разрешённых законом.',
      '',
      '7. Платные и условные функции',
      'Отдельные функции (например, подарки, SCoin) могут иметь условную или фактическую стоимость, отображаемую в интерфейсе. Условия таких функций доводятся до пользователя в момент использования.',
      '',
      '8. Ограничение ответственности',
      'Сервис предоставляется «как есть». Оператор не гарантирует бесперебойную работу и не отвечает за косвенные убытки, потерю данных на стороне пользователя или действия третьих лиц, в пределах, допускаемых применимым правом. Ничто в Соглашении не ограничивает права потребителя, которые нельзя ограничить по закону.',
      '',
      '9. Прекращение доступа',
      'Вы можете прекратить использование Сервиса в любой момент. Оператор может приостановить или прекратить доступ при нарушении Соглашения, требованиях закона или прекращении работы Сервиса.',
      '',
      '10. Изменения Соглашения',
      'Оператор может обновлять Соглашение. Актуальная версия доступна в приложении. Существенные изменения при необходимости могут сопровождаться уведомлением в Сервисе.',
      '',
      '11. Контакты',
      'По вопросам Соглашения: $operatorEmail',
      'Оператор: $operatorName',
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F8FC),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        title: Text(
          title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.black.withValues(alpha: 0.06)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  appName,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF6D5DF6),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.black87,
                  ),
                ),
                const SizedBox(height: 16),
                ...body.map((line) {
                  if (line.isEmpty) return const SizedBox(height: 10);
                  final isH = RegExp(r'^\d+\.\s').hasMatch(line);
                  return Padding(
                    padding: EdgeInsets.only(bottom: isH ? 6 : 4),
                    child: Text(
                      line,
                      style: TextStyle(
                        fontSize: isH ? 14.5 : 13.5,
                        height: 1.45,
                        fontWeight:
                            isH ? FontWeight.w700 : FontWeight.w400,
                        color: Colors.black.withValues(alpha: isH ? 0.88 : 0.72),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthTab extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _AuthTab(
      {required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          color: active ? SLineColors.accentA : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: SLineColors.accentA.withValues(alpha: 0.28),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            fontSize: 14,
            color: active
                ? Colors.white
                : Colors.black.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }
}

class _RegDot extends StatelessWidget {
  final bool active;
  final bool done;
  const _RegDot({required this.active, required this.done});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      width: active || done ? 12 : 8,
      height: active || done ? 12 : 8,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: active || done
            ? SLineColors.accentA
            : Colors.black.withValues(alpha: 0.12),
      ),
    );
  }
}

/// Круглый логотип SLine — как иконка приложения
class _SLineLogoMark extends StatelessWidget {
  final double size;
  const _SLineLogoMark({required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF60A5FA),
            Color(0xFF3B82F6),
            SLineColors.accentA,
          ],
        ),
      ),
      child: Center(
        child: Container(
          width: size * 0.48,
          height: size * 0.42,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(size * 0.18),
              topRight: Radius.circular(size * 0.18),
              bottomRight: Radius.circular(size * 0.18),
              bottomLeft: Radius.circular(size * 0.04),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Декоративный пузырёк чата на фоне
class _FloatChatBubble extends StatelessWidget {
  final String text;
  final bool alignRight;
  final double opacity;
  final double scale;
  const _FloatChatBubble({
    required this.text,
    required this.alignRight,
    required this.opacity,
    required this.scale,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Opacity(
        opacity: opacity.clamp(0.0, 1.0),
        child: Transform.scale(
          scale: scale,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.9),
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(16),
                topRight: const Radius.circular(16),
                bottomLeft: Radius.circular(alignRight ? 16 : 4),
                bottomRight: Radius.circular(alignRight ? 4 : 16),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.1),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1E3A8A),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AuthBlob extends StatelessWidget {
  final double size;
  final Color color;
  const _AuthBlob({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
          ),
        ),
      ),
    );
  }
}

// ── shell ───────────────────────────────────────────────────

class _SLineInAppBanner extends StatefulWidget {
  final SLineInAppNote note;
  final VoidCallback onDismiss;
  const _SLineInAppBanner({super.key, required this.note, required this.onDismiss});
  @override
  State<_SLineInAppBanner> createState() => _SLineInAppBannerState();
}

class _SLineInAppBannerState extends State<_SLineInAppBanner>
    with SingleTickerProviderStateMixin {
  double _drag = 0;
  late final AnimationController _ac;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 280))
      ..forward();
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted) widget.onDismiss();
    });
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = !themeCtrl.light;
    return GestureDetector(
      onVerticalDragUpdate: (d) {
        if (d.delta.dy < 0) {
          setState(() => _drag += d.delta.dy);
        }
      },
      onVerticalDragEnd: (d) {
        if (_drag < -40 || (d.primaryVelocity ?? 0) < -400) {
          widget.onDismiss();
        } else {
          setState(() => _drag = 0);
        }
      },
      onTap: widget.onDismiss,
      child: AnimatedBuilder(
        animation: _ac,
        builder: (_, child) {
          final t = Curves.easeOutCubic.transform(_ac.value);
          return Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, -24 * (1 - t) + _drag),
              child: child,
            ),
          );
        },
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: dark ? const Color(0xE61C1C1E) : const Color(0xF2FFFFFF),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF4C7CF3), Color(0xFF6D5DF6)],
                  ),
                ),
                child: const Icon(Icons.chat_bubble_rounded,
                    color: Colors.white, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(widget.note.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: themeCtrl.text,
                        )),
                    const SizedBox(height: 2),
                    Text(widget.note.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.25,
                          color: themeCtrl.muted,
                        )),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MainShell extends StatefulWidget {
  final User user;
  const MainShell({super.key, required this.user});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  int tab = 2; // Чаты по умолчанию (как в TG)
  Profile? myProfile;
  String? dbError;
  StreamSubscription? _callsSub;
  final Set<String> _shownCalls = {};
  /// Режим выделения чатов на вкладке «Чаты»: нижнее меню скрывается,
  /// чтобы не перекрывать панель действий.
  bool _chatsSelecting = false;
  late final AnimationController _tabAnim;

  @override
  void initState() {
    super.initState();
    _tabAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      value: 1,
    );
    WidgetsBinding.instance.addObserver(this);
    SLineAppLifecycle.setForeground(true);
    SLineDeepLinks.pending.addListener(_consumePendingLink);
    _boot();
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePendingLink());
  }

  bool _openingDeepLink = false;

  Future<void> _consumePendingLink() async {
    final uname = SLineDeepLinks.pending.value;
    if (uname == null || _openingDeepLink || !mounted) return;
    _openingDeepLink = true;
    SLineDeepLinks.pending.value = null;
    try {
      if (!mounted) return;
      await openSlineUsernameLink(context, widget.user, uname,
          myProfile: myProfile);
    } finally {
      _openingDeepLink = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    SLineAppLifecycle.setForeground(fg);
    if (fg) {
      unawaited(_tryActivateOnResume());
      unawaited(claimIncomingTransfers(widget.user.uid));
    }
  }

  int _authEpoch = 0;

  /// После возврата в приложение проверяем, не подтвердил ли пользователь
  /// email/Telegram — тогда активируем аккаунт и пересобираем вкладки.
  Future<void> _tryActivateOnResume() async {
    try {
      final before = await FirebaseDatabase.instance
          .ref('verified_users/${widget.user.uid}')
          .get()
          .timeout(const Duration(seconds: 6));
      if (before.exists && before.value == true) return;
      final ok = await ensureAccountActivated(widget.user.uid);
      if (ok && mounted) {
        setState(() => _authEpoch++);
        unawaited(_boot());
      }
    } catch (_) {}
  }

  Future<void> _boot() async {
    try {
      try {
        await ensureAccountActivated(widget.user.uid)
            .timeout(const Duration(seconds: 12));
      } catch (_) {}
      final p = await ensureWebProfile(widget.user);
      if (mounted) setState(() => myProfile = p);
      try {
        await claimIncomingTransfers(widget.user.uid);
      } catch (_) {}
      try {
        NtfyListener.onMessage = (title, body) {
          if (!mounted) return;
          if (SLineAppLifecycle.isForeground) {
            SLineAppLifecycle.showInApp(title, body);
            return;
          }
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('$title: $body'),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 4),
            ),
          );
        };
        await setupPushNotifications(widget.user);
      } catch (_) {}
    } catch (e) {
      if (mounted && !_isPermError(e)) {
        final msg = permissionHelp(e);
        if (msg.isNotEmpty) setState(() => dbError = msg);
      }
    }
  }

  void _listenIncomingCalls() {
    // звонки отключены
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SLineDeepLinks.pending.removeListener(_consumePendingLink);
    _callsSub?.cancel();
    _tabAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // Планшет: все четыре вкладки (контакты, звонки, чаты, настройки)
    // используют двухпанельную раскладку, панель навигации — под левой колонкой.
    final chatsSplit = slineIsTabletSplit(mq.size);
    final listW = slineTabletListWidth(mq.size);
    return AnimatedBuilder(
      animation: themeCtrl,
      builder: (_, __) => Scaffold(
        backgroundColor: themeCtrl.bg,
        extendBody: true,
        // Панель НЕ через bottomNavigationBar — только Positioned(bottom),
        // иначе GlassTabBar иногда рисуется посреди списка.
        body: Stack(
          fit: StackFit.expand,
          children: [
            Column(
              children: [
                if (dbError != null && dbError!.isNotEmpty)
                  Material(
                    color: SLineColors.danger.withValues(alpha: 0.15),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(dbError!,
                            style: const TextStyle(
                                color: SLineColors.danger, fontSize: 12)),
                      ),
                    ),
                  ),
                Expanded(
                  child: AnimatedBuilder(
                    animation: _tabAnim,
                    child: KeyedSubtree(
                      key: ValueKey('shell_$_authEpoch'),
                      child: IndexedStack(index: tab, children: [
                        ContactsPage(user: widget.user, myProfile: myProfile),
                        CallsPage(user: widget.user, myProfile: myProfile),
                        ChatsPage(
                            user: widget.user,
                            myProfile: myProfile,
                            onProfileTap: (p) => _openProfile(p),
                            onSelectModeChanged: (on) {
                              if (on == _chatsSelecting || !mounted) return;
                              setState(() => _chatsSelecting = on);
                            }),
                        SettingsPage(
                            user: widget.user,
                            myProfile: myProfile,
                            onRefresh: _boot),
                      ]),
                    ),
                    builder: (_, child) {
                      final t = Curves.easeOutCubic.transform(_tabAnim.value);
                      return Opacity(
                        opacity: 0.45 + 0.55 * t,
                        child: Transform.translate(
                          offset: Offset(0, 10 * (1 - t)),
                          child: child,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: ValueListenableBuilder<SLineInAppNote?>(
                  valueListenable: SLineAppLifecycle.inAppNote,
                  builder: (_, note, __) {
                    if (note == null) return const SizedBox.shrink();
                    return _SLineInAppBanner(
                      key: ValueKey(note.id),
                      note: note,
                      onDismiss: () => SLineAppLifecycle.clearInApp(),
                    );
                  },
                ),
              ),
            ),
            // СТРОГО прибито к низу экрана (не к верху Stack).
            // Планшет: все вкладки двухпанельные, панель навигации живёт
            // под левой колонкой (ширина listW), а не по центру экрана.
            // В режиме выделения чатов меню скрыто — панель действий на месте.
            if (!_chatsSelecting)
              Positioned(
                left: 0,
                right: chatsSplit ? null : 0,
                bottom: 0,
                width: chatsSplit ? listW : null,
                child: _TgIosBottomBar(
                  index: tab,
                  onChanged: (i) {
                    HapticFeedback.selectionClick();
                    if (i == tab) return;
                    setState(() => tab = i);
                    _tabAnim.forward(from: 0);
                  },
                  badges: const {},
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _openProfile(Profile p) {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ProfilePage(
            user: widget.user, profile: p, isMe: p.id == widget.user.uid)));
  }

  Widget _nav(IconData i, String l, int idx) {
    final on = tab == idx;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => tab = idx);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: on
                ? SLineColors.accentA.withValues(alpha: 0.12)
                : Colors.transparent,
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AnimatedScale(
              scale: on ? 1.08 : 1.0,
              duration: const Duration(milliseconds: 200),
              child: Icon(i,
                  size: 22,
                  color: on ? SLineColors.accentA : themeCtrl.muted),
            ),
            const SizedBox(height: 2),
            Text(l,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                    color: on ? SLineColors.accentA : themeCtrl.muted)),
          ]),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String name;
  final Color color;
  final String? url;
  final double size;
  final VoidCallback? onTap;
  const _Avatar(
      {required this.name,
      required this.color,
      this.url,
      this.size = 48,
      this.onTap});

  Widget _letter() {
    final hsl = HSLColor.fromColor(color);
    final top = hsl
        .withSaturation((hsl.saturation + 0.06).clamp(0.0, 1.0))
        .withLightness((hsl.lightness + 0.06).clamp(0.0, 1.0))
        .toColor();
    final bottom = hsl
        .withSaturation((hsl.saturation + 0.12).clamp(0.0, 1.0))
        .withLightness((hsl.lightness - 0.12).clamp(0.0, 1.0))
        .toColor();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
      ),
      child: Text(name.isNotEmpty ? name[0].toUpperCase() : '?',
          style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: size * 0.38)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = (url ?? '').trim();
    Widget child;
    if (u.isEmpty) {
      child = _letter();
    } else if (u.startsWith('asset:')) {
      final path = u.substring(6);
      child = ClipOval(
        child: Image.asset(
          path,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _letter(),
        ),
      );
    } else if (!u.startsWith('http://') &&
        !u.startsWith('https://') &&
        !u.startsWith('data:')) {
      // локальный файл
      child = ClipOval(
        child: Image.file(
          File(u),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _letter(),
        ),
      );
    } else if (u.startsWith('data:image')) {
      try {
        final comma = u.indexOf(',');
        final bytes = base64Decode(u.substring(comma + 1));
        child = ClipOval(
          child: Image.memory(bytes, width: size, height: size, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _letter()),
        );
      } catch (_) {
        child = _letter();
      }
    } else {
      child = ClipOval(
        child: Image.network(
          u,
          width: size,
          height: size,
          fit: BoxFit.cover,
          headers: kMediaHeaders,
          errorBuilder: (_, __, ___) => _letter(),
          loadingBuilder: (c, ch, prog) {
            if (prog == null) return ch;
            return Container(
                width: size,
                height: size,
                color: color,
                alignment: Alignment.center,
                child: const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)));
          },
        ),
      );
    }
    if (onTap != null) {
      return GestureDetector(onTap: onTap, child: child);
    }
    return child;
  }
}

// ── chats ───────────────────────────────────────────────────
class ChatsPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  final ValueChanged<Profile>? onProfileTap;
  /// Уведомляет оболочку о режиме выделения чатов, чтобы скрыть нижнее меню
  /// и не перекрывать панель действий.
  final ValueChanged<bool>? onSelectModeChanged;
  const ChatsPage(
      {super.key,
      required this.user,
      this.myProfile,
      this.onProfileTap,
      this.onSelectModeChanged});
  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  StreamSubscription? _pendingCodesSub;
  StreamSubscription? _securityAlertsSub;
  StreamSubscription? _mySessionWatch;
  Map<String, dynamic>? _securityAlert; // id + fields
  final Map<String, ChatPreview> chatsMap = {};
  final Set<String> listening = {};
  final Map<String, StreamSubscription> subs = {};
  StreamSubscription? indexSub;
  StreamSubscription? indexChildSub;
  VoidCallback? _syncListener;
  String? listError;
  /// uid → stories (только активные)
  final Map<String, List<StoryItem>> storiesByUser = {};
  final Set<String> contactIds = {};
  bool storiesLoading = true;
  /// Папки как на вебе: all | private | groups | channels | archive
  String folder = 'all';
  final Set<String> pinnedKeys = {};
  final Set<String> archivedKeys = {};
  final Set<String> mutedKeys = {};
  /// 0 = истории полностью, 1 = схлопнуты (анимация при скролле как в TG)
  double _storiesCollapse = 0;
  /// Режим выделения чатов (как в TG)
  bool selectMode = false;
  final Set<String> selectedKeys = {};
  /// Планшет: выбранный чат справа (split view)
  ChatPreview? _tabletSelected;

  @override
  void initState() {
    super.initState();
    final me = widget.user.uid;
    slTouchUserSession(me);
    _listenSecurityAlerts(me);
    _watchMySession(me);
    final sk = dmPairKey(me, me);
    chatsMap[sk] = ChatPreview(
        chatKey: sk,
        peerId: me,
        peer: Profile.saved(me),
        lastMessage: 'Заметки и файлы',
        lastAt: DateTime.now().millisecondsSinceEpoch,
        isSaved: true,
        kind: 'saved');
    try {
      final indexRef = FirebaseDatabase.instance.ref('user_chat_index/$me');
      indexSub = indexRef.onValue.listen((ev) {
        if (ev.snapshot.exists && ev.snapshot.value is Map) {
          for (final e in (ev.snapshot.value as Map).entries) {
            final v = e.value;
            _attach(e.key.toString(),
                indexData: v is Map ? Map<String, dynamic>.from(v) : null);
          }
        }
      }, onError: (e) {
        if (mounted && !_isPermError(e)) {
          final msg = permissionHelp(e);
          if (msg.isNotEmpty) setState(() => listError = msg);
        }
      });
      // Новый чат в индексе → сразу в список
      indexChildSub = indexRef.onChildAdded.listen((ev) {
        final k = ev.snapshot.key;
        if (k != null && k.isNotEmpty) {
          final v = ev.snapshot.value;
          _attach(k, indexData: v is Map ? Map<String, dynamic>.from(v) : null);
        }
      }, onError: (_) {});
    } catch (e) {
      if (!_isPermError(e)) {
        final msg = permissionHelp(e);
        if (msg.isNotEmpty) listError = msg;
      }
    }
    // Входящие и исходящие чаты теперь приходят через user_chat_index
    // (собеседник пишет булев маркер). Глобальный tables/messages закрыт.
    // Мгновенное обновление после отправки из ChatScreen
    _syncListener = () {
      final k = ChatListSync.lastChatKey.value;
      if (k != null && k.isNotEmpty) _attach(k);
    };
    ChatListSync.lastChatKey.addListener(_syncListener!);

    FirebaseDatabase.instance.ref('chat_msgs').limitToFirst(200).get().then((snap) {
      if (!snap.exists || snap.value is! Map) return;
      for (final k in (snap.value as Map).keys) {
        final key = k.toString();
        if (!key.startsWith('g_') && key.contains(me)) _attach(key);
      }
    }).catchError((_) {});
    _loadContacts();
    _loadStories();
    _loadPinsAndArchive();
    _ensureSLineSystem();
  }

  Future<void> _ensureSLineSystem() async {
    final me = widget.user.uid;
    try {
      await ensureSLineSystemChat(me);
      final key = slineSystemChatKey(me);
      _attach(key);
      final dir = await getApplicationDocumentsDirectory();
      final marker = File('${dir.path}/sl_device_notice_v1.txt');
      final deviceId = 'Android ${DateTime.now().millisecondsSinceEpoch}';
      var should = true;
      try {
        if (await marker.exists()) {
          final prev = await marker.readAsString();
          if (prev.isNotEmpty) should = false;
        }
      } catch (_) {}
      if (should) {
        final uname = widget.myProfile?.username ?? 'user';
        await sendSLineSystemMessage(
          me,
          formatSLineNewDeviceMessage(
            username: uname,
            device: 'Android / SLine App',
            place: 'Неизвестно',
          ),
        );
        try {
          await marker.writeAsString(deviceId);
        } catch (_) {}
      }
      // Коды входа → чат SLine (веб + мобилка)
      _pendingCodesSub?.cancel();
      _pendingCodesSub = FirebaseDatabase.instance
          .ref('pending_login_codes/$me')
          .onChildAdded
          .listen((ev) async {
        if (ev.snapshot.value is! Map) return;
        final d = Map<String, dynamic>.from(ev.snapshot.value as Map);
        final code = (d['code'] ?? '').toString();
        if (code.isEmpty || d['_delivered'] == true) return;
        try {
          await sendSLineSystemMessage(me, formatSLineLoginCodeMessage(code));
          await ev.snapshot.ref.update({'_delivered': true});
        } catch (_) {}
      });
    } catch (_) {}
  }


  Future<void> _loadPinsAndArchive() async {
    final me = widget.user.uid;
    try {
      final p = await FirebaseDatabase.instance.ref('user_pins/$me').get();
      if (p.exists && p.value is Map) {
        pinnedKeys.addAll((p.value as Map).keys.map((e) => e.toString()));
      }
    } catch (_) {}
    try {
      final a = await FirebaseDatabase.instance.ref('user_archive/$me').get();
      if (a.exists && a.value is Map) {
        archivedKeys.addAll((a.value as Map).keys.map((e) => e.toString()));
      }
    } catch (_) {}
    try {
      final m = await FirebaseDatabase.instance.ref('user_mutes/$me').get();
      if (m.exists && m.value is Map) {
        mutedKeys
          ..clear()
          ..addAll((m.value as Map).keys.map((e) => e.toString()));
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _loadContacts() async {
    try {
      final snap = await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}')
          .get();
      final ids = <String>{};
      if (snap.exists && snap.value is Map) {
        for (final k in (snap.value as Map).keys) {
          ids.add(k.toString());
        }
      }
      // люди, с кем уже есть чат — тоже «контакты» для историй (как на вебе)
      for (final c in chatsMap.values) {
        if (!c.isSaved) ids.add(c.peerId);
      }
      if (mounted) setState(() => contactIds.addAll(ids));
    } catch (_) {}
  }

  Future<void> _loadStories() async {
    setState(() => storiesLoading = true);
    try {
      final byUser = <String, List<StoryItem>>{};
      void ingest(dynamic value) {
        if (value is! Map) return;
        for (final e in value.entries) {
          if (e.value is! Map) continue;
          final s = StoryItem.fromMap(
              e.key.toString(), Map<String, dynamic>.from(e.value as Map));
          if (!s.isActive || s.userId.isEmpty) continue;
          final media = (s.mediaUrl ?? '').trim();
          if (media.isEmpty) continue;
          byUser.putIfAbsent(s.userId, () => []).add(s);
        }
      }
      for (final path in ['tables/stories', 'stories']) {
        try {
          final snap = await FirebaseDatabase.instance.ref(path).get();
          if (snap.exists) ingest(snap.value);
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          storiesByUser
            ..clear()
            ..addAll(byUser);
          storiesLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => storiesLoading = false);
    }
  }

  Future<Profile?> _loadChannelOrGroupPeer(String key) async {
    final info = await slResolveEntity(key);
    if (info == null) return null;
    return info.toProfile();
  }

  void _attach(String key, {Map<String, dynamic>? indexData}) {
    if (listening.contains(key)) return;
    listening.add(key);
    final me = widget.user.uid;

    final idxTitle = (indexData?['title'] ??
            indexData?['name'] ??
            indexData?['display_name'] ??
            '')
        .toString()
        .trim();
    var idxAvatar = (indexData?['avatar_url'] ??
            indexData?['avatarUrl'] ??
            indexData?['photo_url'] ??
            '')
        .toString()
        .trim();
    if (idxAvatar.startsWith('//')) idxAvatar = 'https:$idxAvatar';
    final idxChannel = indexData?['is_channel'] == true ||
        (indexData?['type'] ?? '')
            .toString()
            .toLowerCase()
            .contains('channel');
    final idxGroup = indexData?['is_group'] == true;
    final idxPeerId = (indexData?['peer_id'] ?? '').toString().trim();
    final isEntityKey = key.startsWith('c_') ||
        key.startsWith('g_') ||
        idxChannel ||
        idxGroup;

    // Сразу показать канал/группу/сущность из индекса даже без сообщений:
    // имя и тип берём из user_chat_index, затем уточняем из RTDB.
    if (isEntityKey) {
      final seedKind = idxChannel
          ? 'channel'
          : (idxGroup
              ? 'group'
              : (key.startsWith('c_') ? 'channel' : 'group'));
      final seedName = idxTitle.isNotEmpty
          ? idxTitle
          : (seedKind == 'channel' ? 'Канал' : 'Группа');
      final seedPeerId = idxPeerId.isNotEmpty
          ? idxPeerId
          : (key.startsWith('c_') || key.startsWith('g_')
              ? key.substring(2)
              : key);
      final seedProfile = Profile(
        id: key,
        firstName: seedName,
        username: seedKind == 'channel' ? 'channel' : 'group',
        avatarUrl: idxAvatar.isEmpty ? null : idxAvatar,
        color: '#6D5DF6',
        bio:
            (indexData?['owner_id'] ?? indexData?['admin_id'] ?? '').toString(),
      );
      final prevSeed = chatsMap[key];
      final seeded = ChatPreview(
        chatKey: key,
        peerId: seedPeerId,
        peer: seedProfile,
        lastMessage: prevSeed?.lastMessage ?? '',
        lastAt: prevSeed?.lastAt ?? DateTime.now().millisecondsSinceEpoch,
        isSaved: false,
        pinned: prevSeed?.pinned ?? false,
        archived: prevSeed?.archived ?? false,
        kind: seedKind,
        unread: prevSeed?.unread ?? 0,
      );
      if (mounted) {
        setState(() => chatsMap[key] = seeded);
      } else {
        chatsMap[key] = seeded;
      }
      slResolveEntity(
              key,
              entityIdHint: idxPeerId.isNotEmpty
                  ? idxPeerId
                  : (key.startsWith('c_') || key.startsWith('g_')
                      ? key.substring(2)
                      : ''))
          .then((info) {
        if (!mounted) return;
        final cur = chatsMap[key] ?? seeded;
        final kind = info?.kind ?? cur.kind;
        final curPeer = cur.peer;
        final prof = info?.toProfile() ??
            Profile(
              id: key,
              firstName: curPeer?.firstName.trim().isNotEmpty == true
                  ? curPeer!.firstName
                  : seedName,
              username: curPeer?.username.isNotEmpty == true
                  ? curPeer!.username
                  : (kind == 'channel' ? 'channel' : 'group'),
              avatarUrl: curPeer?.avatarUrl ??
                  (idxAvatar.isEmpty ? null : idxAvatar),
              color: '#6D5DF6',
              bio: info?.ownerId ?? curPeer?.bio ?? '',
            );
        final updated = ChatPreview(
          chatKey: key,
          peerId: info?.id ?? cur.peerId,
          peer: prof,
          lastMessage: cur.lastMessage,
          lastAt: cur.lastAt,
          isSaved: false,
          pinned: cur.pinned,
          archived: cur.archived,
          kind: kind,
          unread: cur.unread,
        );
        setState(() {
          chatsMap[key] = updated;
          if (_tabletSelected?.chatKey == key) _tabletSelected = updated;
        });
      }).catchError((_) {});
    }

    subs[key] = chatMsgsRef(key).limitToLast(1).onValue.listen((ev) async {
      ChatMessage? last;
      if (ev.snapshot.exists && ev.snapshot.value is Map) {
        for (final e
            in Map<String, dynamic>.from(ev.snapshot.value as Map).entries) {
          if (e.value is Map) {
            final m = ChatMessage.fromMap(
                e.key, Map<String, dynamic>.from(e.value as Map));
            if (last == null || m.createdAt > last.createdAt) last = m;
          }
        }
      }

      if (last == null) {
        return;
      }

      SlEntityInfo? info;
      if (isEntityKey) {
        info = await slResolveEntity(key, entityIdHint: idxPeerId);
        if (info == null &&
            last.receiverId != null &&
            last.receiverId!.isNotEmpty) {
          info = await slResolveEntity(key, entityIdHint: last.receiverId);
        }
      }

      String peerId = me;
      Profile? peer;
      String kind = 'dm';
      if (isEntityKey) {
        if (info != null) {
          kind = info.kind;
          peer = info.toProfile();
          peerId = info.id;
        } else {
          kind = (key.startsWith('c_') || idxChannel) ? 'channel' : 'group';
          peerId = idxPeerId.isNotEmpty
              ? idxPeerId
              : (key.startsWith('c_') || key.startsWith('g_')
                  ? key.substring(2)
                  : key);
          final curPeer = chatsMap[key]?.peer;
          peer = Profile(
            id: key,
            firstName: idxTitle.isNotEmpty
                ? idxTitle
                : (curPeer?.firstName.trim().isNotEmpty == true
                    ? curPeer!.firstName
                    : (kind == 'channel' ? 'Канал' : 'Группа')),
            username: kind == 'channel' ? 'channel' : 'group',
            avatarUrl:
                curPeer?.avatarUrl ?? (idxAvatar.isEmpty ? null : idxAvatar),
            color: '#6D5DF6',
          );
        }
      } else {
        if (key != dmPairKey(me, me)) {
          if (last.receiverId != null && last.receiverId!.isNotEmpty) {
            peerId = last.senderId == me ? last.receiverId! : last.senderId;
          } else if (key.startsWith('${me}_')) {
            peerId = key.substring(me.length + 1);
          } else if (key.endsWith('_$me')) {
            peerId = key.substring(0, key.length - me.length - 1);
          }
        }
        if (peerId == kSLineSystemUid || key.contains(kSLineSystemUid)) {
          peer = slineSystemProfile();
          peerId = kSLineSystemUid;
        } else if (key == dmPairKey(me, me) || peerId == me) {
          kind = 'saved';
          peerId = me;
          peer = Profile.saved(me);
        } else {
          peer = await loadProfile(peerId);
          peer ??= Profile(
              id: peerId,
              firstName: peerId == kSLineSystemUid ? 'SLine' : 'User',
              username: peerId.length > 6
                  ? peerId.substring(0, 6)
                  : peerId);
        }
      }
      String preview = last.content.trim();
      // Не показывать сырой E2EE JSON в списке
      if (preview.startsWith('{') &&
          (preview.contains('"type":"private"') ||
              preview.contains('"ciphertext"') ||
              preview.contains('"data":'))) {
        preview = '🔒 Сообщение';
      }
      switch (last.type) {
        case 'voice':
          preview = '🎤 Голосовое';
          break;
        case 'circle':
          preview = '⭕ Видеосообщение';
          break;
        case 'image':
        case 'photo':
          preview = '📷 Фото';
          break;
        case 'video':
          preview = '📹 Видео';
          break;
        case 'gif':
          preview = 'GIF';
          break;
        case 'sticker':
          preview = 'Стикер';
          break;
        case 'file':
        case 'document':
          preview = '📎 Файл';
          break;
        case 'gift':
          final gi = last.gift;
          preview = gi != null
              ? '${gi.emoji} ${gi.title}'
              : '🎁 ${SLineGifts.labelFor(last.fileUrl)}';
          break;
        case 'location':
          preview = '📍 Геопозиция';
          break;
        case 'poll':
          preview = '📊 Опрос';
          break;
        case 'text':
        default:
          if (preview.isEmpty) preview = last.type.isEmpty ? 'Сообщение' : last.type;
          // убрать reply prefix в превью
          if (preview.startsWith('↪')) {
            final nl = preview.indexOf('\n');
            if (nl > 0 && nl + 1 < preview.length) {
              preview = preview.substring(nl + 1);
            }
          }
          break;
      }
      final isSavedChat = kind == 'saved';
      final prev = chatsMap[key];
      final updated = ChatPreview(
          chatKey: key,
          peerId: peerId,
          peer: peer,
          lastMessage: preview,
          lastAt: last.createdAt,
          isSaved: isSavedChat,
          pinned: prev?.pinned ?? false,
          archived: prev?.archived ?? false,
          kind: kind,
          unread: prev?.unread ?? 0);
      if (!mounted) return;
      setState(() {
        chatsMap[key] = updated;
        if (_tabletSelected?.chatKey == key) _tabletSelected = updated;
      });
    }, onError: (e) {
      if (mounted && !_isPermError(e)) {
        final msg = permissionHelp(e);
        if (msg.isNotEmpty) setState(() => listError = msg);
      }
    });
  }

  @override
  void dispose() {
    indexSub?.cancel();
    indexChildSub?.cancel();
    if (_syncListener != null) {
      ChatListSync.lastChatKey.removeListener(_syncListener!);
    }
    for (final s in subs.values) {
      s.cancel();
    }
    _pendingCodesSub?.cancel();
    _securityAlertsSub?.cancel();
    _mySessionWatch?.cancel();
    super.dispose();
  }

  void _listenSecurityAlerts(String uid) {
    _securityAlertsSub?.cancel();
    _securityAlertsSub = FirebaseDatabase.instance
        .ref('security_alerts/$uid')
        .onValue
        .listen((ev) async {
      try {
        final myId = await slLocalDeviceId();
        if (!ev.snapshot.exists || ev.snapshot.value is! Map) {
          if (mounted) setState(() => _securityAlert = null);
          return;
        }
        final map = Map<String, dynamic>.from(ev.snapshot.value as Map);
        Map<String, dynamic>? best;
        String? bestId;
        var bestTs = 0;
        for (final e in map.entries) {
          if (e.value is! Map) continue;
          final m = Map<String, dynamic>.from(e.value as Map);
          if (m['status'] != 'pending') continue;
          // не показываем себе алерт о своём же входе
          if ((m['session_id'] ?? '') == myId) continue;
          // не показываем старые алерты (> 24ч)
          final ts0 = int.tryParse((m['created_at'] ?? 0).toString()) ?? 0;
          if (ts0 > 0 && DateTime.now().millisecondsSinceEpoch - ts0 > 86400000) continue;
          final ts = int.tryParse((m['created_at'] ?? 0).toString()) ?? 0;
          if (ts >= bestTs) {
            bestTs = ts;
            best = m;
            bestId = e.key.toString();
          }
        }
        if (mounted) {
          setState(() {
            if (best != null && bestId != null) {
              _securityAlert = {...best, '_id': bestId};
            } else {
              _securityAlert = null;
            }
          });
        }
      } catch (_) {}
    });
  }

  void _watchMySession(String uid) {
    _mySessionWatch?.cancel();
    () async {
      final myId = await slLocalDeviceId();
      // Гарантируем запись своего сеанса, иначе onValue приходит пустым → ложный logout
      try {
        await slTouchUserSession(uid, announceLogin: false);
      } catch (_) {}
      var everExisted = false;
      _mySessionWatch = FirebaseDatabase.instance
          .ref('user_sessions/$uid/$myId')
          .onValue
          .listen((ev) async {
        if (ev.snapshot.exists) {
          everExisted = true;
          return;
        }
        // Выходим только если сеанс УЖЕ был и его удалили («Нет, не я»)
        if (!everExisted) {
          // ещё не создан — не выходим, пробуем записать
          try {
            await slTouchUserSession(uid, announceLogin: false);
          } catch (_) {}
          return;
        }
        try {
          final u = FirebaseAuth.instance.currentUser;
          if (u != null && u.uid == uid) {
            await FirebaseAuth.instance.signOut();
          }
        } catch (_) {}
      });
    }();
  }

  Future<void> _onSecurityYes() async {
    final a = _securityAlert;
    if (a == null) return;
    final id = (a['_id'] ?? '').toString();
    await slConfirmSecurityAlert(widget.user.uid, id);
    if (mounted) setState(() => _securityAlert = null);
  }

  Future<void> _onSecurityNo() async {
    final a = _securityAlert;
    if (a == null) return;
    final id = (a['_id'] ?? '').toString();
    final sid = (a['session_id'] ?? '').toString();
    await slRejectSecurityAlert(widget.user.uid, id, sid);
    if (mounted) setState(() => _securityAlert = null);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Сеанс завершён. Если это были не вы — смените пароль.')),
      );
    }
  }

  Widget _buildSecurityBanner() {
    final a = _securityAlert;
    if (a == null) return const SizedBox.shrink();
    final device = (a['device'] ?? 'Неизвестное устройство').toString();
    final place = (a['place'] ?? 'Неизвестно').toString();
    final dark = !themeCtrl.light;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: dark ? themeCtrl.panel : themeCtrl.bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Кто-то получил доступ к Вашим чатам…',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              color: themeCtrl.text,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Обнаружен вход в Ваш аккаунт с $device, $place. Это были Вы?',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.35,
              color: themeCtrl.muted,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: _onSecurityYes,
                  child: const Text('Да, это я',
                      style: TextStyle(
                          color: Color(0xFF3B82F6),
                          fontWeight: FontWeight.w600)),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: _onSecurityNo,
                  child: const Text('Нет, не я!',
                      style: TextStyle(
                          color: Color(0xFFFF3B30),
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }


  List<ChatPreview> get list {
    var l = chatsMap.values.map((c) {
      final pin = pinnedKeys.contains(c.chatKey) || c.pinned;
      final arch = archivedKeys.contains(c.chatKey) || c.archived;
      return ChatPreview(
        chatKey: c.chatKey,
        peerId: c.peerId,
        peer: c.peer,
        lastMessage: c.lastMessage,
        lastAt: c.lastAt,
        isSaved: c.isSaved,
        pinned: pin,
        archived: arch,
        kind: c.kind,
      );
    }).toList();
    switch (folder) {
      case 'private':
        l = l.where((c) => c.kind == 'dm' || c.kind == 'saved').toList();
        break;
      case 'groups':
        l = l.where((c) => c.kind == 'group').toList();
        break;
      case 'channels':
        l = l.where((c) => c.kind == 'channel').toList();
        break;
      case 'archive':
        l = l.where((c) => c.archived).toList();
        break;
      default:
        l = l.where((c) => !c.archived).toList();
    }
    l.sort((a, b) {
      if (a.isSaved != b.isSaved) return a.isSaved ? -1 : 1;
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.lastAt.compareTo(a.lastAt);
    });
    return l;
  }

  Future<void> _togglePin(ChatPreview c) async {
    final next = !pinnedKeys.contains(c.chatKey);
    setState(() {
      if (next) {
        pinnedKeys.add(c.chatKey);
      } else {
        pinnedKeys.remove(c.chatKey);
      }
    });
    try {
      await FirebaseDatabase.instance
          .ref('user_pins/${widget.user.uid}/${c.chatKey}')
          .set(next ? true : null);
    } catch (_) {}
  }

  Future<void> _toggleArchive(ChatPreview c) async {
    final next = !archivedKeys.contains(c.chatKey);
    setState(() {
      if (next) {
        archivedKeys.add(c.chatKey);
      } else {
        archivedKeys.remove(c.chatKey);
      }
    });
    try {
      await FirebaseDatabase.instance
          .ref('user_archive/${widget.user.uid}/${c.chatKey}')
          .set(next ? true : null);
    } catch (_) {}
  }

  Future<void> _toggleMute(ChatPreview c) async {
    final next = !mutedKeys.contains(c.chatKey);
    setState(() {
      if (next) {
        mutedKeys.add(c.chatKey);
      } else {
        mutedKeys.remove(c.chatKey);
      }
    });
    try {
      await FirebaseDatabase.instance
          .ref('user_mutes/${widget.user.uid}/${c.chatKey}')
          .set(next ? true : null);
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(next
              ? 'Уведомления отключены'
              : 'Уведомления включены'),
        ),
      );
    }
  }

  /// Удаление группы/канала: админ выбирает «Передать права и выйти» или «Удалить навсегда»
  Future<void> _deleteGroupOrChannel(ChatPreview c) async {
    final me = widget.user.uid;
    final info = await slResolveEntity(c.chatKey,
        entityIdHint: c.peerId.isNotEmpty ? c.peerId : null);
    final isChannel = info?.isChannel ??
        (c.kind == 'channel' || c.chatKey.startsWith('c_'));
    final id = info?.id ??
        ((c.chatKey.startsWith('c_') || c.chatKey.startsWith('g_'))
            ? c.chatKey.substring(2)
            : c.peerId);
    final entityRoot = info?.root ?? (isChannel ? 'channels' : 'groups');
    final membersPath = isChannel ? 'channel_members/$id' : 'group_members/$id';
    final label = isChannel ? 'канал' : 'группу';
    final Label = isChannel ? 'Канал' : 'Группу';

    // Проверяем, админ ли
    bool isAdmin = info != null &&
        ((info.adminId.isNotEmpty && info.adminId == me) ||
            (info.ownerId.isNotEmpty && info.ownerId == me));
    String? currentAdmin = info?.adminId;
    try {
      if (!isAdmin) {
        final mPath = isChannel
            ? 'channel_members/$id/$me'
            : 'group_members/$id/$me';
        final ms = await FirebaseDatabase.instance.ref(mPath).get();
        if (ms.exists && ms.value is Map) {
          final role = (ms.value as Map)['role']?.toString() ?? '';
          if (role == 'admin' || role == 'owner') isAdmin = true;
        }
      }
    } catch (_) {}

    if (!isAdmin) {
      // Просто выйти
      final ok = await showModalBottomSheet<bool>(
            context: context,
            backgroundColor: Colors.transparent,
            builder: (ctx) => _confirmSheet(
              ctx,
              title: 'Выйти из $label?',
              actionLabel: 'Выйти',
            ),
          ) ??
          false;
      if (!ok) return;
      try {
        await FirebaseDatabase.instance.ref('$membersPath/$me').remove();
        await FirebaseDatabase.instance
            .ref('user_chat_index/$me/${c.chatKey}')
            .remove();
      } catch (_) {}
      if (mounted) {
        setState(() {
          chatsMap.remove(c.chatKey);
          subs.remove(c.chatKey)?.cancel();
          listening.remove(c.chatKey);
          if (_tabletSelected?.chatKey == c.chatKey) _tabletSelected = null;
        });
      }
      return;
    }

    // Админ: выбор действия
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isLight = themeCtrl.light;
        final bg = isLight ? Colors.white : themeCtrl.panel;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                        child: Text(
                          'Удалить $label?',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: isLight ? Colors.black54 : Colors.white70,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Text(
                          'Вы администратор. Можно передать права другому участнику и выйти, либо удалить $label для всех.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: isLight ? Colors.black45 : Colors.white54,
                          ),
                        ),
                      ),
                      Divider(
                          height: 1,
                          color: isLight ? Colors.black12 : Colors.white12),
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: TextButton(
                          onPressed: () =>
                              Navigator.pop(ctx, 'transfer'),
                          child: Text(
                            'Передать права и выйти',
                            style: TextStyle(
                              color: SLineColors.accentA,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      Divider(
                          height: 1,
                          color: isLight ? Colors.black12 : Colors.white12),
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: TextButton(
                          onPressed: () => Navigator.pop(ctx, 'delete'),
                          child: Text(
                            'Удалить $Label навсегда',
                            style: const TextStyle(
                              color: Color(0xFFFF3B30),
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  height: 52,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(
                      'Отменить',
                      style: TextStyle(
                        color: SLineColors.accentA,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (action == null) return;

    if (action == 'transfer') {
      // Список участников для передачи
      final members = <Profile>[];
      try {
        final ms = await FirebaseDatabase.instance.ref(membersPath).get();
        if (ms.exists && ms.value is Map) {
          for (final e in (ms.value as Map).entries) {
            final uid = e.key.toString();
            if (uid == me) continue;
            final p = await loadProfile(uid);
            if (p != null) members.add(p);
          }
        }
      } catch (_) {}

      if (members.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  'Нет других участников. Удалите навсегда или добавьте кого-то.')));
        }
        return;
      }

      final newAdmin = await showModalBottomSheet<Profile>(
        context: context,
        backgroundColor: themeCtrl.panel,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Кому передать права?',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: themeCtrl.text,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: members.length,
                  itemBuilder: (_, i) {
                    final p = members[i];
                    return ListTile(
                      leading: _Avatar(
                          name: p.displayName,
                          color: p.colorValue,
                          url: p.avatarUrl),
                      title: Text(p.displayName),
                      subtitle: Text(p.username.isNotEmpty
                          ? '@${p.username}'
                          : ''),
                      onTap: () => Navigator.pop(ctx, p),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
      if (newAdmin == null) return;

      try {
        final path = '$entityRoot/$id';
        await FirebaseDatabase.instance
            .ref(path)
            .update({'admin_id': newAdmin.id});
        // owner_id по правилам нельзя менять не-staff, но пробуем best-effort
        try {
          await FirebaseDatabase.instance
              .ref(path)
              .update({'owner_id': newAdmin.id});
        } catch (_) {}
        slInvalidateEntityCache();
        if (isChannel) {
          await FirebaseDatabase.instance
              .ref('channel_members/$id/${newAdmin.id}')
              .update({'role': 'admin'});
          try {
            await FirebaseDatabase.instance
                .ref('group_members/$id/${newAdmin.id}')
                .update({'role': 'admin'});
          } catch (_) {}
          await FirebaseDatabase.instance
              .ref('channel_members/$id/$me')
              .remove();
        } else {
          await FirebaseDatabase.instance
              .ref('group_members/$id/${newAdmin.id}')
              .update({'role': 'admin'});
          await FirebaseDatabase.instance
              .ref('group_members/$id/$me')
              .remove();
        }
        await FirebaseDatabase.instance
            .ref('user_chat_index/$me/${c.chatKey}')
            .remove();
        if (mounted) {
          setState(() {
            chatsMap.remove(c.chatKey);
            subs.remove(c.chatKey)?.cancel();
            listening.remove(c.chatKey);
            if (_tabletSelected?.chatKey == c.chatKey) _tabletSelected = null;
          });
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  'Права переданы ${newAdmin.displayName}, вы вышли')));
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
        }
      }
      return;
    }

    if (action == 'delete') {
      final confirm = await showModalBottomSheet<bool>(
            context: context,
            backgroundColor: Colors.transparent,
            builder: (ctx) => _confirmSheet(
              ctx,
              title: 'Удалить $Label навсегда для всех?',
              body:
                  'Сообщения, участники и данные будут удалены. Восстановить нельзя.',
              actionLabel: 'Удалить навсегда',
            ),
          ) ??
          false;
      if (!confirm) return;
      try {
        // Удалить members у всех + их индекс
        final ms = await FirebaseDatabase.instance.ref(membersPath).get();
        if (ms.exists && ms.value is Map) {
          for (final uid in (ms.value as Map).keys) {
            try {
              await FirebaseDatabase.instance
                  .ref('user_chat_index/$uid/${c.chatKey}')
                  .remove();
            } catch (_) {}
          }
        }
        await FirebaseDatabase.instance.ref(membersPath).remove();
        // Удаляем узел сущности во всех корнях (channels/groups/tables/*)
        await slDeleteEntityNodes(id, isChannel);
        slInvalidateEntityCache();
        try {
          await chatMsgsRef(c.chatKey).remove();
        } catch (_) {}
        await FirebaseDatabase.instance
            .ref('user_chat_index/$me/${c.chatKey}')
            .remove();
        if (mounted) {
          setState(() {
            chatsMap.remove(c.chatKey);
            subs.remove(c.chatKey)?.cancel();
            listening.remove(c.chatKey);
            if (_tabletSelected?.chatKey == c.chatKey) _tabletSelected = null;
          });
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('$Label удалён(а) для всех')));
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
        }
      }
    }
  }

  Widget _confirmSheet(BuildContext ctx,
      {required String title, String? body, required String actionLabel}) {
    final isLight = themeCtrl.light;
    final bg = isLight ? Colors.white : themeCtrl.panel;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: isLight ? Colors.black54 : Colors.white70,
                      ),
                    ),
                  ),
                  if (body != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Text(
                        body,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: isLight ? Colors.black45 : Colors.white54,
                        ),
                      ),
                    ),
                  Divider(
                      height: 1,
                      color: isLight ? Colors.black12 : Colors.white12),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(
                        actionLabel,
                        style: const TextStyle(
                          color: Color(0xFFFF3B30),
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              height: 52,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(
                  'Отменить',
                  style: TextStyle(
                    color: SLineColors.accentA,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool get _isTabletSplit => slineIsTabletSplit(MediaQuery.sizeOf(context));

  void openChat(ChatPreview c) async {
    if (selectMode) {
      _toggleSelect(c.chatKey);
      return;
    }
    // Планшет: любой чат (личный, группа, канал) открывается справа без push.
    // Список слева остаётся видимым, выбор сохраняется при смене вкладок/повороте.
    if (_isTabletSplit) {
      HapticFeedback.selectionClick();
      setState(() => _tabletSelected = c);
      return;
    }
    final isChannelChat = c.kind == 'channel' || c.chatKey.startsWith('c_');
    final isEntityChat = isChannelChat ||
        c.kind == 'group' ||
        c.chatKey.startsWith('g_');
    if (isEntityChat) {
      final info = await slResolveEntity(c.chatKey,
          entityIdHint: c.peerId.isNotEmpty ? c.peerId : null);
      final isChannel = info?.isChannel ?? isChannelChat;
      // peer_id из индекса — это ключ узла (для веб-сущностей совпадает с
      // chatKey g_..., для мобильных — push-id без префикса).
      final id = info?.id ??
          (c.peerId.isNotEmpty
              ? c.peerId
              : (c.chatKey.startsWith('c_') || c.chatKey.startsWith('g_')
                  ? c.chatKey.substring(2)
                  : c.chatKey));
      if (isChannel) {
        var isAdmin = info != null &&
            (info.adminId == widget.user.uid ||
                info.ownerId == widget.user.uid);
        final slug = info?.slug.isNotEmpty == true
            ? info!.slug
            : (c.peer?.username ?? '');
        final desc = info?.description ?? '';
        final isPublic = info?.isPublic ?? true;
        if (!isAdmin) {
          try {
            final ms = await FirebaseDatabase.instance
                .ref('channel_members/$id/${widget.user.uid}')
                .get();
            if (ms.exists && ms.value is Map) {
              final role = (ms.value as Map)['role']?.toString() ?? '';
              if (role == 'admin' || role == 'owner') isAdmin = true;
            }
          } catch (_) {}
        }
        if (!mounted) return;
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ChannelScreen(
            user: widget.user,
            channelId: id,
            chatKey: c.chatKey,
            channelName: info?.name ?? c.peer?.displayName ?? 'Канал',
            avatarUrl: info?.avatarUrl ?? c.peer?.avatarUrl,
            description: desc,
            isAdmin: isAdmin,
            isPublic: isPublic,
            slug: slug,
          ),
        ));
        return;
      }
      final peer = info?.toProfile() ??
          c.peer ??
          Profile(
              id: c.chatKey,
              firstName: 'Группа',
              username: 'group',
              color: '#6D5DF6');
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ChatScreen(
              user: widget.user,
              peer: peer,
              chatKey: c.chatKey,
              myProfile: widget.myProfile)));
      return;
    }
    final peer = c.peer ??
        Profile(
            id: c.peerId,
            firstName: 'User',
            username: c.peerId.substring(0, c.peerId.length.clamp(0, 6)));
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatScreen(
            user: widget.user,
            peer: c.isSaved ? Profile.saved(widget.user.uid) : peer,
            chatKey: c.chatKey,
            myProfile: widget.myProfile)));
  }

  void _enterSelect(String key) {
    HapticFeedback.mediumImpact();
    setState(() {
      selectMode = true;
      selectedKeys
        ..clear()
        ..add(key);
    });
    widget.onSelectModeChanged?.call(true);
  }

  void _toggleSelect(String key) {
    setState(() {
      if (selectedKeys.contains(key)) {
        selectedKeys.remove(key);
        if (selectedKeys.isEmpty) selectMode = false;
      } else {
        selectedKeys.add(key);
      }
    });
    widget.onSelectModeChanged?.call(selectMode);
  }

  void _exitSelect() {
    final was = selectMode;
    setState(() {
      selectMode = false;
      selectedKeys.clear();
    });
    if (was) widget.onSelectModeChanged?.call(false);
  }

  Future<void> _deleteSelected() async {
    final keys = selectedKeys.toList();
    for (final k in keys) {
      setState(() {
        chatsMap.remove(k);
        subs.remove(k)?.cancel();
        listening.remove(k);
        pinnedKeys.remove(k);
        archivedKeys.remove(k);
        if (_tabletSelected?.chatKey == k) _tabletSelected = null;
      });
      try {
        await FirebaseDatabase.instance
            .ref('user_chat_index/${widget.user.uid}/$k')
            .remove();
      } catch (_) {}
      try {
        await FirebaseDatabase.instance
            .ref('user_pins/${widget.user.uid}/$k')
            .remove();
      } catch (_) {}
      try {
        await FirebaseDatabase.instance
            .ref('user_archive/${widget.user.uid}/$k')
            .remove();
      } catch (_) {}
    }
    if (mounted) {
      _exitSelect();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Удалено: ${keys.length}')),
      );
    }
  }

  Future<void> _archiveSelected() async {
    final keys = selectedKeys.toList();
    for (final k in keys) {
      setState(() => archivedKeys.add(k));
      try {
        await FirebaseDatabase.instance
            .ref('user_archive/${widget.user.uid}/$k')
            .set(true);
      } catch (_) {}
    }
    if (mounted) {
      _exitSelect();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('В архиве: ${keys.length}')),
      );
    }
  }

  Future<void> _unarchiveSelected() async {
    final keys = selectedKeys.toList();
    for (final k in keys) {
      setState(() => archivedKeys.remove(k));
      try {
        await FirebaseDatabase.instance
            .ref('user_archive/${widget.user.uid}/$k')
            .remove();
      } catch (_) {}
    }
    if (mounted) {
      _exitSelect();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Из архива: ${keys.length}')),
      );
    }
  }

  Future<void> _muteSelected() async {
    final keys = selectedKeys.toList();
    final me = widget.user.uid;
    // Если все выбранные уже muted → включаем, иначе выключаем
    final allMuted =
        keys.isNotEmpty && keys.every((k) => mutedKeys.contains(k));
    for (final k in keys) {
      setState(() {
        if (allMuted) {
          mutedKeys.remove(k);
        } else {
          mutedKeys.add(k);
        }
      });
      try {
        await FirebaseDatabase.instance
            .ref('user_mutes/$me/$k')
            .set(allMuted ? null : true);
      } catch (_) {}
    }
    if (mounted) {
      _exitSelect();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(allMuted
                ? 'Уведомления включены: ${keys.length}'
                : 'Уведомления отключены: ${keys.length}')),
      );
    }
  }

  void _markReadSelected() {
    // Пока нет счётчика непрочитанных — просто выходим
    final n = selectedKeys.length;
    _exitSelect();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(n <= 1
              ? 'Отмечено как прочитанное'
              : 'Прочитано: $n')),
    );
  }

  void _openSearch() {
    final tablet = _isTabletSplit;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => SearchPage(
            user: widget.user,
            myProfile: widget.myProfile,
            onOpenChat: (p) {
              Navigator.pop(context);
              final me = widget.user.uid;
              final isSaved = p.isSaved || p.id == me;
              final key = dmPairKey(me, isSaved ? me : p.id);
              final preview = ChatPreview(
                chatKey: key,
                peerId: isSaved ? me : p.id,
                peer: isSaved ? Profile.saved(me) : p,
                isSaved: isSaved,
                kind: isSaved ? 'saved' : 'dm',
              );
              if (tablet) {
                openChat(preview);
              } else {
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ChatScreen(
                        user: widget.user,
                        peer: preview.peer!,
                        chatKey: key,
                        myProfile: widget.myProfile)));
              }
            },
            onPickEntity: tablet
                ? (info) {
                    Navigator.pop(context);
                    openChat(info.toChatPreview(
                        lastMessage: info.fallbackName,
                        lastAt: DateTime.now().millisecondsSinceEpoch));
                  }
                : null)));
  }

  @override
  Widget build(BuildContext context) {
    final items = list;
    final tablet = _isTabletSplit;
    final listPane = SafeArea(
      bottom: false,
      child: Column(
        children: [
          if (_securityAlert != null) _buildSecurityBanner(),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n is ScrollUpdateNotification && n.depth == 0) {
                  final dy = n.scrollDelta ?? 0;
                  final next =
                      (_storiesCollapse + dy / 90.0).clamp(0.0, 1.0);
                  if ((next - _storiesCollapse).abs() > 0.01) {
                    setState(() => _storiesCollapse = next);
                  }
                }
                return false;
              },
              child: CustomScrollView(
              slivers: [
                // Шапка «Чаты» + кнопки сжимается вместе с историями
                if (_storiesCollapse < 0.98)
                  ...[
                SliverToBoxAdapter(
                  child: Opacity(
                    opacity: (1 - _storiesCollapse).clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(0, -12 * _storiesCollapse),
                      child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
                    child: Row(children: [
                      if (selectMode) ...[
                        TextButton(
                          onPressed: _exitSelect,
                          child: const Text('Готово'),
                        ),
                        Expanded(
                          child: Text(
                            selectedKeys.isEmpty
                                ? 'Выберите чаты'
                                : 'Выбрано: ${selectedKeys.length}',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w700,
                                color: themeCtrl.text),
                          ),
                        ),
                        const SizedBox(width: 56),
                      ] else ...[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Чаты',
                                  style: TextStyle(
                                      fontSize: 30,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.6,
                                      color: themeCtrl.text)),
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Text(
                                  '${items.length} ${_tgChatsWord(items.length)}',
                                  style: TextStyle(
                                      fontSize: 12.5, color: themeCtrl.muted),
                                ),
                              ),
                            ],
                          ),
                        ),
                        _TgHeaderAction(
                            icon: Icons.search_rounded, onTap: _openSearch),
                        const SizedBox(width: 8),
                        _TgHeaderAction(
                            icon: Icons.edit_square,
                            onTap: _showCreateMenu,
                            filled: true),
                      ],
                    ]),
                  ),
                    ),
                    ),
                  ),
                  ], // end collapse header
                if (!selectMode) ...[
                  // Истории: схлопываются при скролле (как в TG видео 1)
                  SliverToBoxAdapter(
                    child: ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: (1.0 - _storiesCollapse * 0.92)
                            .clamp(0.0, 1.0),
                        child: Opacity(
                          opacity: (1.0 - _storiesCollapse).clamp(0.0, 1.0),
                          child: Transform.scale(
                            scale: 1.0 - _storiesCollapse * 0.15,
                            alignment: Alignment.topCenter,
                            child: SizedBox(
                              height: 96,
                              child: _buildStoriesBar(items),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: (38 * (1.0 - _storiesCollapse * 0.45))
                          .clamp(32.0, 38.0),
                      child: Opacity(
                        opacity: (1.0 - _storiesCollapse * 0.5).clamp(0.4, 1.0),
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding:
                              const EdgeInsets.symmetric(horizontal: 12),
                          children: [
                            for (final f in const [
                              ('all', 'Все'),
                              ('private', 'Личные'),
                              ('groups', 'Группы'),
                              ('channels', 'Каналы'),
                              ('archive', 'Архив'),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: GestureDetector(
                                  onTap: () => setState(() => folder = f.$1),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: folder == f.$1
                                          ? SLineColors.accentA
                                          : themeCtrl.input,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Text(
                                      f.$2,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: folder == f.$1
                                            ? Colors.white
                                            : themeCtrl.text,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                if (listError != null && listError!.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(listError!,
                          style: const TextStyle(
                              color: SLineColors.danger, fontSize: 12)),
                    ),
                  ),
                if (!selectMode)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      child: GestureDetector(
                        onTap: _openSearch,
                        child: Container(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: themeCtrl.input,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(children: [
                            Icon(Icons.search_rounded,
                                color: themeCtrl.muted, size: 20),
                            const SizedBox(width: 8),
                            Text('Поиск',
                                style: TextStyle(
                                    color: themeCtrl.muted, fontSize: 15.5)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (_, i) {
                      final c = items[i];
                      final peer = c.peer;
                      final selected = selectedKeys.contains(c.chatKey);
                      final activeOnTablet =
                          tablet && _tabletSelected?.chatKey == c.chatKey;
                      // Плавное появление строки списка (как в Telegram).
                      return TweenAnimationBuilder<double>(
                        key: ValueKey('row_in_${c.chatKey}'),
                        tween: Tween(begin: 0, end: 1),
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        builder: (_, t, child) => Opacity(
                          opacity: t,
                          child: Transform.translate(
                            offset: Offset(-12 * (1 - t), 0),
                            child: child,
                          ),
                        ),
                        child: _SwipeChatRow(
                        isSaved: c.isSaved,
                        pinned: c.pinned,
                        isArchived: archivedKeys.contains(c.chatKey) ||
                            c.archived,
                        isMuted: mutedKeys.contains(c.chatKey),
                        enabled: !selectMode,
                        onOpen: () => openChat(c),
                        onLongPress: () => _enterSelect(c.chatKey),
                        onPin: () => _togglePin(c),
                        onArchive: () => _toggleArchive(c),
                        onMute: () => _toggleMute(c),
                        onUnread: () {
                          // Пометить как непрочитанное (локально + индекс)
                          setState(() {
                            final cur = chatsMap[c.chatKey];
                            if (cur != null) {
                              chatsMap[c.chatKey] = ChatPreview(
                                chatKey: cur.chatKey,
                                peerId: cur.peerId,
                                peer: cur.peer,
                                lastMessage: cur.lastMessage,
                                lastAt: cur.lastAt,
                                isSaved: cur.isSaved,
                                kind: cur.kind,
                                pinned: cur.pinned,
                                unread: (cur.unread < 1) ? 1 : cur.unread,
                              );
                            }
                          });
                        },
                        onDelete: () async {
                          if (c.isSaved) {
                            final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text(
                                        'Вы точно хотите очистить избранное?'),
                                    content: const Text(
                                        'Восстановить сохранённые сообщения, медиа и файлы не получится'),
                                    actions: [
                                      TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, false),
                                          child: const Text('Отменить')),
                                      TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, true),
                                          child: const Text(
                                              'Очистить избранное',
                                              style: TextStyle(
                                                  color: Color(0xFFE53955)))),
                                    ],
                                  ),
                                ) ??
                                false;
                            if (!ok) return;
                            try {
                              await chatMsgsRef(c.chatKey).remove();
                            } catch (_) {}
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text('Избранное очищено')));
                            }
                            return;
                          }
                          // Группа/канал: у админа — передать права или удалить навсегда
                          if (c.kind == 'channel' ||
                              c.kind == 'group' ||
                              c.chatKey.startsWith('c_') ||
                              c.chatKey.startsWith('g_')) {
                            await _deleteGroupOrChannel(c);
                            return;
                          }
                          // Обычный чат — убрать только у себя
                          try {
                            await FirebaseDatabase.instance
                                .ref(
                                    'user_chat_index/${widget.user.uid}/${c.chatKey}')
                                .remove();
                          } catch (_) {}
                          setState(() {
                            chatsMap.remove(c.chatKey);
                            subs.remove(c.chatKey)?.cancel();
                            listening.remove(c.chatKey);
                            if (_tabletSelected?.chatKey == c.chatKey) {
                              _tabletSelected = null;
                            }
                          });
                        },
                        child: _TgChatListTile(
                          preview: c,
                          peer: peer,
                          selected: selected,
                          active: activeOnTablet,
                          selectMode: selectMode,
                          muted: mutedKeys.contains(c.chatKey),
                          pinned: c.pinned,
                          timeLabel: () {
                            if (c.lastAt <= 0) return '';
                            final dt = DateTime.fromMillisecondsSinceEpoch(
                                c.lastAt);
                            final now = DateTime.now();
                            if (dt.year == now.year &&
                                dt.month == now.month &&
                                dt.day == now.day) {
                              final hh = dt.hour.toString().padLeft(2, "0");
                              final mm = dt.minute.toString().padLeft(2, "0");
                              return "$hh:$mm";
                            }
                            const months = [
                              '', 'янв', 'фев', 'мар', 'апр', 'мая', 'июн',
                              'июл', 'авг', 'сен', 'окт', 'ноя', 'дек'
                            ];
                            if (now.difference(dt).inDays < 7) {
                              const days = [
                                'пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'
                              ];
                              return days[dt.weekday - 1];
                            }
                            return "${dt.day} ${months[dt.month]}";
                          }(),
                        ),
                      ),
                      );
                    },
                    childCount: items.length,
                  ),
                ),
                // Место под стеклянную нижнюю панель (контент просвечивает)
                SliverToBoxAdapter(
                    child: SizedBox(height: selectMode ? 80 : 88)),
              ],
            ), // CustomScrollView
            ), // NotificationListener
          ), // Expanded
          if (selectMode)
            Material(
              color: themeCtrl.panel.withValues(alpha: 0.97),
              elevation: 8,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _selAction(
                        Icons.done_all,
                        'Прочитать',
                        selectedKeys.isEmpty ? null : _markReadSelected,
                      ),
                      _selAction(
                        folder == 'archive'
                            ? Icons.unarchive_outlined
                            : Icons.archive_outlined,
                        folder == 'archive' ? 'Из архива' : 'В архив',
                        selectedKeys.isEmpty
                            ? null
                            : (folder == 'archive'
                                ? _unarchiveSelected
                                : _archiveSelected),
                      ),
                      _selAction(
                        selectedKeys.isNotEmpty &&
                                selectedKeys
                                    .every((k) => mutedKeys.contains(k))
                            ? Icons.notifications_active_outlined
                            : Icons.notifications_off_outlined,
                        selectedKeys.isNotEmpty &&
                                selectedKeys
                                    .every((k) => mutedKeys.contains(k))
                            ? 'Вкл. уведомл.'
                            : 'Откл. уведомл.',
                        selectedKeys.isEmpty ? null : _muteSelected,
                      ),
                      _selAction(
                        Icons.delete_outline,
                        'Удалить',
                        selectedKeys.isEmpty ? null : _deleteSelected,
                        danger: true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (!tablet) return listPane;

    // Живой выбранный чат: берём актуальную версию из chatsMap, чтобы превью
    // и профиль обновлялись, а выбор сохранялся при повороте и смене вкладок.
    final stored = _tabletSelected;
    final sel = stored == null ? null : (chatsMap[stored.chatKey] ?? stored);
    Widget right;
    if (sel == null) {
      right = const _TabletEmptyPane(key: ValueKey('right_empty'));
    } else {
      final peer = sel.peer ??
          Profile(
            id: sel.peerId,
            firstName: sel.kind == 'channel'
                ? 'Канал'
                : (sel.kind == 'group' ? 'Группа' : 'User'),
            username: sel.kind == 'channel'
                ? 'channel'
                : (sel.kind == 'group'
                    ? 'group'
                    : sel.peerId.substring(0, sel.peerId.length.clamp(0, 6))),
          );
      final pane = _TabletChatPane(
        key: ValueKey('tablet_${sel.chatKey}'),
        user: widget.user,
        myProfile: widget.myProfile,
        chatKey: sel.chatKey,
        peer: sel.isSaved ? Profile.saved(widget.user.uid) : peer,
        kindHint: sel.isSaved ? 'saved' : sel.kind,
        entityIdHint: sel.peerId,
      );
      right = KeyedSubtree(
        key: ValueKey('right_${sel.chatKey}'),
        child: pane,
      );
    }

    return _SLineTabletSplit(list: listPane, right: right);
  }

  Widget _selAction(IconData icon, String label, VoidCallback? onTap,
      {bool danger = false}) {
    final color = onTap == null
        ? themeCtrl.muted.withValues(alpha: 0.4)
        : (danger ? SLineColors.danger : themeCtrl.text);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 12, color: color)),
          ],
        ),
      ),
    );
  }

  void _showCreateMenu() {
    final tablet = _isTabletSplit;
    final uid = widget.user.uid;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StartChatPage(
        user: widget.user,
        myProfile: widget.myProfile,
        onTabletOpenDm: tablet
            ? (p) {
                if (!mounted) return;
                openChat(ChatPreview(
                  chatKey: dmPairKey(uid, p.id),
                  peerId: p.id,
                  peer: p,
                  kind: 'dm',
                ));
              }
            : null,
        onTabletPickEntity: tablet
            ? (info) {
                if (!mounted) return;
                openChat(info.toChatPreview(
                    lastMessage: info.fallbackName,
                    lastAt: DateTime.now().millisecondsSinceEpoch));
              }
            : null,
      ),
    ));
  }


  bool _userHasStories(String uid) {
    final list = storiesByUser[uid];
    if (list == null || list.isEmpty) return false;
    return list.any((s) => (s.mediaUrl ?? '').trim().isNotEmpty);
  }

  Widget _buildStoriesBar(List<ChatPreview> items) {
    final me = widget.user.uid;
    for (final c in items) {
      if (!c.isSaved) contactIds.add(c.peerId);
    }
    final friendUids = <String>[];
    final interestingUids = <String>[];
    for (final uid in storiesByUser.keys) {
      if (uid == me) continue;
      // Не показываем кольцо, если у человека нет активных историй
      if (!_userHasStories(uid)) continue;
      if (contactIds.contains(uid)) {
        friendUids.add(uid);
      } else {
        interestingUids.add(uid);
      }
    }
    final myStories = _userHasStories(me) ? (storiesByUser[me] ?? []) : <StoryItem>[];

    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        _storyAdd(),
        if (myStories.isNotEmpty)
          _storyRing(
            label: 'Моя',
            name: widget.myProfile?.displayName ?? 'Я',
            color: widget.myProfile?.colorValue ?? SLineColors.accentA,
            url: widget.myProfile?.avatarUrl,
            onTap: () => _openStories(me, 'Моя'),
          ),
        ...friendUids.map((uid) {
          Profile? peer;
          for (final c in items) {
            if (c.peerId == uid && c.peer != null) {
              peer = c.peer;
              break;
            }
          }
          return _StoryRingLoader(
            uid: uid,
            peer: peer,
            onTap: (p) =>
                _openStories(uid, p?.displayName ?? 'История'),
          );
        }),
        if (interestingUids.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(children: [
              GestureDetector(
                onTap: () => _openInteresting(interestingUids),
                child: Container(
                  width: 60,
                  height: 60,
                  padding: const EdgeInsets.all(3),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [
                      Color(0xFF2AABEE),
                      Color(0xFF3390EC),
                      Color(0xFF1E88E5),
                    ]),
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: themeCtrl.bg,
                    ),
                    alignment: Alignment.center,
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(colors: [
                          Color(0xFF2AABEE),
                          Color(0xFF3390EC),
                        ]),
                      ),
                      child: const Icon(Icons.explore_rounded,
                          color: Colors.white, size: 26),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: 66,
                child: Text(
                  'Интересное',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: themeCtrl.muted),
                ),
              ),
            ]),
          ),
      ],
    );
  }

  void _openStories(String uid, String title, {String? avatar}) {
    final list = storiesByUser[uid] ?? [];
    final urls = list
        .map((s) => s.mediaUrl)
        .whereType<String>()
        .map((u) => u.trim())
        .where((u) => u.isNotEmpty)
        .toList();
    if (urls.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StoryViewer(
        name: title,
        avatar: avatar,
        mediaUrls: urls,
      ),
    ));
  }

  void _openInteresting(List<String> uids) {
    final urls = <String>[];
    for (final uid in uids) {
      for (final s in storiesByUser[uid] ?? []) {
        if (s.mediaUrl != null && s.mediaUrl!.isNotEmpty) {
          urls.add(s.mediaUrl!);
        }
      }
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StoryViewer(
        name: 'Интересное',
        mediaUrls: urls,
      ),
    ));
  }

  Widget _storyRing({
    required String label,
    required String name,
    required Color color,
    String? url,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(children: [
        GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                  colors: [SLineColors.accentA, SLineColors.accentB]),
            ),
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration:
                  BoxDecoration(shape: BoxShape.circle, color: themeCtrl.bg),
              child: _Avatar(name: name, color: color, url: url, size: 52),
            ),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: 64,
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: themeCtrl.muted)),
        ),
      ]),
    );
  }


  Future<void> _publishStory() async {
    // как на вебе: выбор источника → галерея / камера / видео
    final src = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: themeCtrl.hover,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Из галереи'),
            onTap: () => Navigator.pop(ctx, 'gallery'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Камера'),
            onTap: () => Navigator.pop(ctx, 'camera'),
          ),
          ListTile(
            leading: const Icon(Icons.videocam_outlined),
            title: const Text('Видео из галереи'),
            onTap: () => Navigator.pop(ctx, 'video'),
          ),
        ]),
      ),
    );
    if (src == null) return;
    try {
      String? path;
      var type = 'image';
      if (src == 'camera') {
        try {
          final x = await ImagePicker()
              .pickImage(source: ImageSource.camera, imageQuality: 85);
          path = x?.path;
        } catch (_) {
          path = null;
        }
        // Если камеры нет — галерея
        if (path == null || path.isEmpty) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                  content: Text('Камера недоступна, откройте галерею')),
            );
          }
          path = await showModalBottomSheet<String>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) =>
                const InAppGalleryPicker(requestType: RequestType.image),
          );
        }
      } else if (src == 'video') {
        type = 'video';
        path = await showModalBottomSheet<String>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) =>
              const InAppGalleryPicker(requestType: RequestType.video),
        );
      } else {
        path = await showModalBottomSheet<String>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) =>
              const InAppGalleryPicker(requestType: RequestType.image),
        );
      }
      if (path == null || path.isEmpty) return;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Публикация…')));
      }
      final url = await B2Storage.uploadFile(
          File(path), 'stories', widget.user.uid);
      final now = DateTime.now();
      final payload = {
        'user_id': widget.user.uid,
        'media_url': url,
        'type': type,
        'created_at': now.toIso8601String(),
        'expires_at': now.add(const Duration(hours: 24)).toIso8601String(),
      };
      // Пишем и в tables/stories, и в stories (как на вебе / разные rules)
      Object? lastStoryErr;
      for (final path in ['tables/stories', 'stories']) {
        try {
          final ref = FirebaseDatabase.instance.ref(path).push();
          await ref.set({...payload, 'id': ref.key});
          lastStoryErr = null;
          break;
        } catch (e) {
          lastStoryErr = e;
        }
      }
      if (lastStoryErr != null) throw lastStoryErr;
      await _loadStories();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('История опубликована')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Widget _storyAdd() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(children: [
        GestureDetector(
          onTap: () => _publishStory(),
          child: Stack(clipBehavior: Clip.none, children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: themeCtrl.input,
                  border: Border.all(
                      color: SLineColors.accentA.withValues(alpha: 0.5),
                      width: 1.5)),
              child: Icon(Icons.add_rounded,
                  color: SLineColors.accentA, size: 28),
            ),
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: SLineColors.accentA,
                  shape: BoxShape.circle,
                  border: Border.all(color: themeCtrl.bg, width: 2),
                ),
                child:
                    const Icon(Icons.add, color: Colors.white, size: 14),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: 68,
          child: Text('Моя история',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: themeCtrl.muted)),
        ),
      ]),
    );
  }
}


class _StoryRingLoader extends StatelessWidget {
  final String uid;
  final Profile? peer;
  final void Function(Profile?) onTap;
  const _StoryRingLoader(
      {required this.uid, this.peer, required this.onTap});
  @override
  Widget build(BuildContext context) {
    if (peer != null) {
      return _ring(peer!);
    }
    return FutureBuilder<Profile?>(
      future: loadProfile(uid),
      builder: (ctx, snap) {
        final p = snap.data;
        if (p == null) {
          return const SizedBox(width: 72, height: 96);
        }
        return _ring(p);
      },
    );
  }

  Widget _ring(Profile p) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(children: [
        GestureDetector(
          onTap: () => onTap(p),
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                  colors: [SLineColors.accentA, SLineColors.accentB]),
            ),
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                  shape: BoxShape.circle, color: themeCtrl.bg),
              child: _Avatar(
                  name: p.displayName,
                  color: p.colorValue,
                  url: p.avatarUrl,
                  size: 52),
            ),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: 64,
          child: Text(p.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: themeCtrl.muted)),
        ),
      ]),
    );
  }
}



/// Ячейка чата в стиле Telegram iOS
class _TgChatListTile extends StatelessWidget {
  final ChatPreview preview;
  final Profile? peer;
  final bool selected;
  final bool active;
  final bool selectMode;
  final bool muted;
  final bool pinned;
  final String timeLabel;
  const _TgChatListTile({
    required this.preview,
    required this.peer,
    required this.selected,
    this.active = false,
    required this.selectMode,
    required this.muted,
    required this.pinned,
    required this.timeLabel,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = !themeCtrl.light;
    final name = preview.isSaved
        ? 'Избранное'
        : (peer?.displayName ??
            (preview.kind == 'channel'
                ? 'Канал'
                : preview.kind == 'group'
                    ? 'Группа'
                    : 'Чат'));
    final unread = preview.unread;
    final subtitleColor = themeCtrl.muted;
    final nameColor = themeCtrl.text;
    final divider = themeCtrl.line;
    final bg = selected
        ? SLineColors.accentA.withValues(alpha: isDark ? 0.22 : 0.14)
        : active
            ? SLineColors.accentA.withValues(alpha: isDark ? 0.14 : 0.09)
            : Colors.transparent;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      color: bg,
      child: Column(
        children: [
          // Не фиксируем высоту: при крупном системном шрифте
          // (textScale >= 1.3) контент больше 76 px и даёт RenderFlex overflow.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  if (selectMode) ...[
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected
                              ? SLineColors.accentA
                              : Colors.transparent,
                          border: Border.all(
                            color: selected
                                ? SLineColors.accentA
                                : subtitleColor,
                            width: 1.6,
                          ),
                        ),
                        child: selected
                            ? const Icon(Icons.check,
                                size: 14, color: Colors.white)
                            : null,
                      ),
                    ),
                  ],
                  _avatar(),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: -0.2,
                                          color: nameColor,
                                        ),
                                      ),
                                    ),
                                    if (preview.kind == 'channel') ...[
                                      const SizedBox(width: 4),
                                      Icon(Icons.campaign,
                                          size: 14, color: subtitleColor),
                                    ],
                                    if (preview.kind == 'group') ...[
                                      const SizedBox(width: 4),
                                      Icon(Icons.group,
                                          size: 14, color: subtitleColor),
                                    ],
                                    if (muted) ...[
                                      const SizedBox(width: 4),
                                      Icon(Icons.volume_off,
                                          size: 14, color: subtitleColor),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                timeLabel,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: unread > 0
                                      ? SLineColors.accentA
                                      : subtitleColor,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  preview.lastMessage.isEmpty
                                      ? 'Нет сообщений'
                                      : preview.lastMessage,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    height: 1.2,
                                    color: subtitleColor,
                                  ),
                                ),
                              ),
                              if (pinned && unread < 1) ...[
                                const SizedBox(width: 6),
                                Icon(Icons.push_pin,
                                    size: 16, color: subtitleColor),
                              ],
                              if (unread > 0) ...[
                                const SizedBox(width: 8),
                                Container(
                                  constraints:
                                      const BoxConstraints(minWidth: 20),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: muted
                                        ? subtitleColor
                                        : SLineColors.accentA,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    unread > 99 ? '99+' : '$unread',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      height: 1.15,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 78),
            child: Divider(height: 0.5, thickness: 0.5, color: divider),
          ),
        ],
      ),
    );
  }

  Widget _avatar() {
    const size = 56.0;
    if (preview.isSaved || preview.kind == 'saved') {
      return Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF6EC3F5), Color(0xFF2A9EF0)],
          ),
        ),
        child: const Icon(Icons.bookmark_rounded,
            color: Colors.white, size: 28),
      );
    }
    final p = peer;
    final url = p?.avatarUrl;
    final letter = () {
      final n = p?.displayName ?? '?';
      return n.isEmpty ? '?' : n[0].toUpperCase();
    }();
    final color = p?.colorValue ?? SLineColors.accentA;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(color, Colors.white, 0.15)!,
            color,
          ],
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: url != null && url.isNotEmpty
          ? SLineNetImage(
              url: url, width: size, height: size, fit: BoxFit.cover)
          : Center(
              child: Text(
                letter,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
    );
  }
}

class _SwipeChatRow extends StatefulWidget {
  final Widget child;
  final VoidCallback onOpen;
  final VoidCallback onDelete;
  final VoidCallback? onPin;
  final VoidCallback? onArchive;
  final VoidCallback? onMute;
  final VoidCallback? onUnread;
  final VoidCallback? onLongPress;
  final bool isSaved;
  final bool pinned;
  final bool isArchived;
  final bool isMuted;
  final bool enabled;
  const _SwipeChatRow(
      {required this.child,
      required this.onOpen,
      required this.onDelete,
      this.onPin,
      this.onArchive,
      this.onMute,
      this.onUnread,
      this.onLongPress,
      this.isSaved = false,
      this.pinned = false,
      this.isArchived = false,
      this.isMuted = false,
      this.enabled = true});
  @override
  State<_SwipeChatRow> createState() => _SwipeChatRowState();
}

/// Свайп как в MAX:
/// вправо → «Не прочитан» + «Закрепить» (далеко → растягивается «Не прочитан»)
/// влево  → «Откл. звук» + «Удалить» (далеко → растягивается «Удалить»/«Очистить»)
/// полный свайп + отпускание → диалог «Вы точно хотите …?»
class _SwipeChatRowState extends State<_SwipeChatRow>
    with SingleTickerProviderStateMixin {
  double dx = 0;
  bool _pressed = false;
  static const btnW = 88.0;
  static const twoBtns = 176.0;
  /// Порог «далёкого» свайпа — кнопка растягивается на всю ширину
  static const fullThreshold = 220.0;

  late final AnimationController _snap;

  @override
  void initState() {
    super.initState();
    _snap = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 220));
  }

  @override
  void dispose() {
    _snap.dispose();
    super.dispose();
  }

  Future<void> _confirmAndRun({
    required String title,
    required String actionLabel,
    String? body,
    required VoidCallback action,
  }) async {
    final ok = await showModalBottomSheet<bool>(
          context: context,
          backgroundColor: Colors.transparent,
          builder: (ctx) {
            final isLight = themeCtrl.light;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: isLight
                            ? Colors.white
                            : themeCtrl.panel,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                            child: Text(
                              title,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: isLight
                                    ? Colors.black54
                                    : Colors.white70,
                              ),
                            ),
                          ),
                          if (body != null)
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: Text(
                                body,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: isLight
                                      ? Colors.black45
                                      : Colors.white54,
                                ),
                              ),
                            ),
                          Divider(
                              height: 1,
                              color: isLight
                                  ? Colors.black12
                                  : Colors.white12),
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: TextButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: Text(
                                actionLabel,
                                style: const TextStyle(
                                  color: Color(0xFFFF3B30),
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      height: 52,
                      decoration: BoxDecoration(
                        color: isLight
                            ? Colors.white
                            : themeCtrl.panel,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(
                          'Отменить',
                          style: TextStyle(
                            color: SLineColors.accentA,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ) ??
        false;
    setState(() => dx = 0);
    if (ok) action();
  }

  Future<void> _onDragEnd(DragEndDetails d) async {
    final v = d.primaryVelocity ?? 0;
    // Полный свайп влево → удалить/очистить с подтверждением
    if (dx < -fullThreshold || (dx < -120 && v < -800)) {
      setState(() => dx = -MediaQuery.of(context).size.width * 0.55);
      await Future.delayed(const Duration(milliseconds: 80));
      if (!mounted) return;
      if (widget.isSaved) {
        await _confirmAndRun(
          title: 'Вы точно хотите очистить избранное?',
          body:
              'Восстановить сохранённые сообщения, медиа и файлы не получится',
          actionLabel: 'Очистить избранное',
          action: widget.onDelete,
        );
      } else {
        await _confirmAndRun(
          title: 'Вы точно хотите удалить чат?',
          body: 'Чат исчезнет из списка. История на сервере может остаться.',
          actionLabel: 'Удалить',
          action: widget.onDelete,
        );
      }
      return;
    }
    // Полный свайп вправо → «Не прочитан» (мягкое действие без диалога)
    if (dx > fullThreshold || (dx > 120 && v > 800)) {
      setState(() => dx = 0);
      widget.onUnread?.call();
      return;
    }
    // Обычный snap к открытым кнопкам или закрытие
    setState(() {
      if (dx > 48 || v > 400) {
        dx = twoBtns;
      } else if (dx < -40 || v < -350) {
        dx = widget.isSaved ? -btnW : -twoBtns;
      } else {
        dx = 0;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bg = themeCtrl.light ? Colors.white : const Color(0xFF0E1218);
    final screenW = MediaQuery.of(context).size.width;
    // Насколько «далеко» уехали влево/вправо
    final leftReveal = dx.clamp(-screenW, 0.0).abs();
    final rightReveal = dx.clamp(0.0, screenW);

    // Растягивание крайней кнопки при глубоком свайпе (как в MAX)
    final deleteExpanded = leftReveal > twoBtns + 20;
    double deleteW;
    double muteW;
    if (widget.isSaved) {
      muteW = 0;
      deleteW = leftReveal.clamp(0.0, screenW * 0.75);
    } else if (deleteExpanded) {
      muteW = 0;
      deleteW = leftReveal.clamp(btnW, screenW * 0.75);
    } else {
      // Сначала появляется «Удалить», потом «Откл. звук»
      deleteW = leftReveal.clamp(0.0, btnW);
      muteW = (leftReveal - btnW).clamp(0.0, btnW);
    }

    final unreadExpanded = rightReveal > twoBtns + 20;
    double unreadW;
    double pinW;
    if (unreadExpanded) {
      pinW = 0;
      unreadW = rightReveal.clamp(btnW, screenW * 0.75);
    } else {
      // Сначала «Не прочитан», потом «Закрепить»
      unreadW = rightReveal.clamp(0.0, btnW);
      pinW = (rightReveal - btnW).clamp(0.0, btnW);
    }

    // Высота не фиксирована: ячейка чата (76+ px) выше 72 px
    // давала BOTTOM OVERFLOWED BY 4.5 PIXELS.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 72),
      child: Stack(children: [
        if (widget.enabled) ...[
          // LEFT (свайп вправо): Не прочитан + Закрепить
          Positioned.fill(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              if (unreadW > 0)
                _actionBtn(
                  const Color(0xFF2A6AF0),
                  Icons.chat_bubble_rounded,
                  'Не прочитан',
                  () {
                    setState(() => dx = 0);
                    widget.onUnread?.call();
                  },
                  width: unreadW,
                ),
              if (pinW > 0)
                _actionBtn(
                  const Color(0xFF34C759),
                  widget.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  widget.pinned ? 'Откреп.' : 'Закрепить',
                  () {
                    setState(() => dx = 0);
                    widget.onPin?.call();
                  },
                  width: pinW,
                ),
              const Spacer(),
            ]),
          ),
          // RIGHT (свайп влево)
          Positioned.fill(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              const Spacer(),
              if (widget.isSaved) ...[
                if (deleteW > 0)
                  _actionBtn(
                    const Color(0xFFE53975),
                    Icons.delete_outline_rounded,
                    'Очистить',
                    () async {
                      await _confirmAndRun(
                        title: 'Вы точно хотите очистить избранное?',
                        body:
                            'Восстановить сохранённые сообщения, медиа и файлы не получится',
                        actionLabel: 'Очистить избранное',
                        action: widget.onDelete,
                      );
                    },
                    width: deleteW,
                  ),
              ] else ...[
                if (muteW > 0)
                  _actionBtn(
                    const Color(0xFFFF9500),
                    widget.isArchived
                        ? Icons.unarchive_outlined
                        : (widget.isMuted
                            ? Icons.notifications_active_outlined
                            : Icons.notifications_off_outlined),
                    widget.isArchived
                        ? 'Из архива'
                        : (widget.isMuted
                            ? 'Вкл. уведомл.'
                            : 'Откл. уведомл.'),
                    () {
                      setState(() => dx = 0);
                      if (widget.isArchived) {
                        widget.onArchive?.call();
                      } else {
                        (widget.onMute ?? widget.onArchive)?.call();
                      }
                    },
                    width: muteW,
                  ),
                if (deleteW > 0)
                  _actionBtn(
                    const Color(0xFFFF2D55),
                    Icons.delete_outline_rounded,
                    'Удалить',
                    () async {
                      await _confirmAndRun(
                        title: 'Вы точно хотите удалить чат?',
                        body:
                            'Чат исчезнет из списка. История на сервере может остаться.',
                        actionLabel: 'Удалить',
                        action: widget.onDelete,
                      );
                    },
                    width: deleteW,
                  ),
              ],
            ]),
          ),
        ],
        Transform.translate(
          offset: Offset(widget.enabled ? dx : 0, 0),
          child: Material(
            color: bg,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: widget.enabled
                  ? (_) {
                      if (!_pressed) setState(() => _pressed = true);
                    }
                  : null,
              onTapUp: widget.enabled
                  ? (_) {
                      if (_pressed) setState(() => _pressed = false);
                    }
                  : null,
              onTapCancel: widget.enabled
                  ? () {
                      if (_pressed) setState(() => _pressed = false);
                    }
                  : null,
              onHorizontalDragStart: widget.enabled
                  ? (_) {
                      if (_pressed) setState(() => _pressed = false);
                    }
                  : null,
              onHorizontalDragUpdate: widget.enabled
                  ? (d) {
                      setState(() {
                        dx = (dx + d.delta.dx)
                            .clamp(-screenW * 0.75, screenW * 0.75);
                      });
                    }
                  : null,
              onHorizontalDragEnd:
                  widget.enabled ? _onDragEnd : null,
              onLongPress: widget.onLongPress,
              onTap: () {
                if (dx.abs() > 8 && widget.enabled) {
                  setState(() => dx = 0);
                } else {
                  widget.onOpen();
                }
              },
              child: AnimatedScale(
                scale: _pressed ? 0.975 : 1.0,
                duration: const Duration(milliseconds: 110),
                curve: Curves.easeOut,
                child: widget.child,
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _actionBtn(Color c, IconData i, String t, VoidCallback? onTap,
      {double width = 88}) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 40),
      width: width,
      color: c,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: width < 36
              ? const SizedBox.shrink()
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(i, color: Colors.white, size: width > 70 ? 24 : 20),
                    if (width > 56) ...[
                      const SizedBox(height: 2),
                      Text(
                        t,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

// ── search page ─────────────────────────────────────────────
class SearchPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  final ValueChanged<Profile> onOpenChat;
  /// Планшет: выбрать канал/группу в правой панели без перехода на весь экран.
  final ValueChanged<SlEntityInfo>? onPickEntity;
  final bool focusNew;
  const SearchPage(
      {super.key,
      required this.user,
      this.myProfile,
      required this.onOpenChat,
      this.onPickEntity,
      this.focusNew = false});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final q = TextEditingController();
  List<Profile> results = [];
  List<SlEntityInfo> entities = [];
  bool loading = false;
  Timer? deb;

  @override
  void initState() {
    super.initState();
    _load('');
  }

  @override
  void dispose() {
    deb?.cancel();
    q.dispose();
    super.dispose();
  }

  Future<void> _load(String query) async {
    setState(() => loading = true);
    try {
      final qn = query.trim().toLowerCase();
      if (qn.length < 2) {
        final snap = await profilesRef().limitToFirst(40).get();
        final list = <Profile>[];
        if (snap.exists && snap.value is Map) {
          for (final e in (snap.value as Map).entries) {
            if (e.key.toString() == widget.user.uid) continue;
            if (e.value is Map) {
              list.add(Profile.fromMap(
                  e.key.toString(), Map<String, dynamic>.from(e.value as Map)));
            }
          }
        }
        if (mounted) {
          setState(() {
            results = list;
            entities = [];
          });
        }
      } else {
        final list =
            await searchProfiles(query, excludeUid: widget.user.uid);
        // Публичные каналы и группы по названию/username во всех корнях
        final ent = <SlEntityInfo>[];
        final seen = <String>{};
        const roots = <(String, bool)>[
          ('channels', true),
          ('groups', false),
          ('tables/channels', true),
          ('tables/groups', false),
        ];
        for (final r in roots) {
          try {
            final cs = await FirebaseDatabase.instance
                .ref(r.$1)
                .get()
                .timeout(const Duration(seconds: 8));
            if (!cs.exists || cs.value is! Map) continue;
            for (final e in (cs.value as Map).entries) {
              if (e.value is! Map) continue;
              final d = Map<String, dynamic>.from(e.value as Map);
              final type = (d['type'] ?? d['kind'] ?? '')
                  .toString()
                  .toLowerCase();
              final isChannel = r.$2 || type.contains('channel');
              if (d['public'] == false ||
                  d['is_public'] == false ||
                  d['isPublic'] == false) {
                continue;
              }
              final id = e.key.toString();
              final name = (d['name'] ??
                      d['title'] ??
                      d['displayName'] ??
                      d['display_name'] ??
                      '')
                  .toString();
              final slug = (d['slug'] ?? d['username'] ?? '').toString();
              if (!name.toLowerCase().contains(qn) &&
                  !slug.toLowerCase().contains(qn)) {
                continue;
              }
              final chatKey = slEntityIndexKeyFor(id, d, isChannel);
              if (chatKey.isEmpty) continue;
              if (!seen.add('${isChannel ? 'c' : 'g'}:$id')) continue;
              ent.add(SlEntityInfo.fromData(
                id: id,
                data: d,
                isChannel: isChannel,
                root: r.$1,
                chatKey: chatKey,
              ));
            }
          } catch (_) {}
        }
        if (mounted) {
          setState(() {
            results = list;
            entities = ent;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _openEntity(SlEntityInfo info) {
    if (widget.onPickEntity != null) {
      widget.onPickEntity!(info);
      return;
    }
    final uid = widget.user.uid;
    if (info.isChannel) {
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChannelScreen(
          user: widget.user,
          channelId: info.id,
          chatKey: info.chatKey,
          channelName: info.name,
          avatarUrl: info.avatarUrl,
          description: info.description,
          isAdmin: info.adminId == uid || info.ownerId == uid,
          isPublic: info.isPublic,
          slug: info.slug,
        ),
      ));
    } else {
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatScreen(
          user: widget.user,
          peer: info.toProfile(),
          chatKey: info.chatKey,
          myProfile: widget.myProfile,
        ),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: themeCtrl,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: themeCtrl.bg,
          body: SafeArea(
            bottom: false,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 12, 8),
                child: Row(children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Icon(Icons.arrow_back_ios_new_rounded,
                        size: 20, color: themeCtrl.text),
                  ),
                  Expanded(
                    child: Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: themeCtrl.input,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(children: [
                        Icon(Icons.search_rounded,
                            size: 19, color: themeCtrl.muted),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: q,
                            autofocus: true,
                            style: TextStyle(
                                color: themeCtrl.text, fontSize: 15.5),
                            cursorColor: SLineColors.accentA,
                            decoration: InputDecoration(
                              hintText: 'Люди, каналы, группы, @username',
                              hintStyle: TextStyle(
                                  color: themeCtrl.muted, fontSize: 15),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                            onChanged: (v) {
                              deb?.cancel();
                              deb = Timer(const Duration(milliseconds: 300),
                                  () => _load(v));
                              setState(() {});
                            },
                          ),
                        ),
                        if (q.text.isNotEmpty)
                          GestureDetector(
                            onTap: () {
                              q.clear();
                              deb?.cancel();
                              _load('');
                              setState(() {});
                            },
                            child: Icon(Icons.close_rounded,
                                size: 18, color: themeCtrl.muted),
                          ),
                      ]),
                    ),
                  ),
                ]),
              ),
              Expanded(
                child: loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(
                        padding: const EdgeInsets.only(top: 4, bottom: 40),
                        children: [
                          const _TgSectionLabel('Быстрый доступ'),
                          _TgCard(
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => widget
                                    .onOpenChat(Profile.saved(widget.user.uid)),
                                child: Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(12, 9, 8, 9),
                                  child: Row(children: [
                                    Container(
                                      width: 46,
                                      height: 46,
                                      decoration: const BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: LinearGradient(
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                            colors: [
                                              Color(0xFFF7B955),
                                              Color(0xFFF08A24)
                                            ]),
                                      ),
                                      child: const Icon(Icons.bookmark_rounded,
                                          color: Colors.white, size: 22),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text('Избранное',
                                                style: TextStyle(
                                                    fontSize: 16,
                                                    fontWeight: FontWeight.w600,
                                                    color: themeCtrl.text)),
                                            const SizedBox(height: 2),
                                            Text('Заметки и файлы',
                                                style: TextStyle(
                                                    fontSize: 13,
                                                    color: themeCtrl.muted)),
                                          ]),
                                    ),
                                    const _TgChevron(),
                                  ]),
                                ),
                              ),
                            ),
                          ),
                          if (entities.isNotEmpty) ...[
                            _TgSectionLabel(
                                'Каналы и группы · ${entities.length}'),
                            _TgCard(
                              child: Column(children: [
                                for (var i = 0; i < entities.length; i++) ...[
                                  if (i > 0) const _TgRowDivider(indent: 72),
                                  _entityRow(entities[i]),
                                ],
                              ]),
                            ),
                          ],
                          if (results.isNotEmpty) ...[
                            _TgSectionLabel('Люди · ${results.length}'),
                            _TgCard(
                              child: Column(children: [
                                for (var i = 0; i < results.length; i++) ...[
                                  if (i > 0) const _TgRowDivider(indent: 72),
                                  _personRow(results[i]),
                                ],
                              ]),
                            ),
                          ],
                          if (entities.isEmpty && results.isEmpty)
                            const Padding(
                              padding: EdgeInsets.only(top: 48),
                              child: _TgEmptyState(
                                icon: Icons.search_off_rounded,
                                title: 'Ничего не найдено',
                                subtitle:
                                    'Попробуйте изменить запрос\nили найти человека по @username',
                              ),
                            ),
                        ],
                      ),
              ),
            ]),
          ),
        );
      },
    );
  }

  Widget _entityRow(SlEntityInfo info) {
    final kindLabel = info.isChannel ? 'канал' : 'группа';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openEntity(info),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
          child: Row(children: [
            _Avatar(
                name: info.name,
                color: SLineColors.accentB,
                url: info.avatarUrl,
                size: 46),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(info.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: themeCtrl.text)),
                    const SizedBox(height: 2),
                    Text(
                        info.slug.isNotEmpty
                            ? '@${info.slug} · $kindLabel'
                            : kindLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13, color: themeCtrl.muted)),
                  ]),
            ),
            Icon(
                info.isChannel
                    ? Icons.campaign_rounded
                    : Icons.groups_rounded,
                size: 18,
                color: themeCtrl.muted),
            const SizedBox(width: 2),
            const _TgChevron(),
          ]),
        ),
      ),
    );
  }

  Widget _personRow(Profile p) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => widget.onOpenChat(p),
        onLongPress: () {
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  ProfilePage(user: widget.user, profile: p, isMe: false)));
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
          child: Row(children: [
            _Avatar(
                name: p.displayName,
                color: p.colorValue,
                url: p.avatarUrl,
                size: 46),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: themeCtrl.text)),
                    const SizedBox(height: 2),
                    Text(
                        p.username.isNotEmpty
                            ? '@${p.username}'
                            : 'в SLine',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13, color: themeCtrl.muted)),
                  ]),
            ),
            const _TgChevron(),
          ]),
        ),
      ),
    );
  }
}

// ── profile ─────────────────────────────────────────────────
class ProfilePage extends StatefulWidget {
  final User user;
  final Profile profile;
  final bool isMe;
  const ProfilePage(
      {super.key,
      required this.user,
      required this.profile,
      required this.isMe});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool isContact = false;
  late final nameC =
      TextEditingController(text: widget.profile.firstName);
  late final bioC = TextEditingController(text: widget.profile.bio ?? '');
  late final avatarC =
      TextEditingController(text: widget.profile.avatarUrl ?? '');
  bool saving = false;

  @override
  void initState() {
    super.initState();
    _checkContact();
  }

  Future<void> _checkContact() async {
    if (widget.isMe) return;
    try {
      final snap = await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}/${widget.profile.id}')
          .get();
      if (mounted) setState(() => isContact = snap.exists);
    } catch (_) {}
  }

  Future<void> _startCall({required bool audioOnly}) async {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Звонки временно отключены')),
    );
  }


  String? _localAvatarPath;

  Future<void> _pickAvatar() async {
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 70,
        maxWidth: 512,
        maxHeight: 512,
      );
      if (x == null) return;
      final file = File(x.path);
      if (!await file.exists()) {
        throw Exception('Файл не найден');
      }
      // Сразу превью
      setState(() {
        saving = true;
        _localAvatarPath = x.path;
      });
      final url = await B2Storage.uploadAvatar(file, widget.user.uid)
          .timeout(const Duration(seconds: 40));
      if (url.isEmpty) throw Exception('Пустой URL');
      avatarC.text = url;
      await profilesRef()
          .child(widget.user.uid)
          .update({
            'avatar_url': url,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .timeout(const Duration(seconds: 15));
      if (mounted) {
        setState(() {
          saving = false;
          _localAvatarPath = null; // теперь из URL
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Аватар обновлён')));
      }
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Аватар: $e'),
            duration: const Duration(seconds: 6),
          ),
        );
      }
    }
  }

  Future<void> _save() async {
    setState(() => saving = true);
    try {
      await profilesRef().child(widget.user.uid).update({
        'first_name': nameC.text.trim(),
        'bio': bioC.text.trim(),
        'avatar_url': avatarC.text.trim().isEmpty ? null : avatarC.text.trim(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Сохранено')));
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _addContact() async {
    try {
      await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}/${widget.profile.id}')
          .set(true);
      if (mounted) {
        setState(() => isContact = true);
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Добавлен в контакты')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _sendGiftFromProfile() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: themeCtrl.panel,
      isScrollControlled: true,
      builder: (ctx) => _GiftPickerSheet(uid: widget.user.uid),
    );
    if (id == null || !mounted) return;
    final def = SLineGifts.byId(id);
    if (def == null) return;
    final uid = widget.user.uid;
    // Для своего профиля получатель — всегда текущий пользователь
    // (подарок себе: сообщение в «Избранное», подарок в свой инвентарь).
    final peerUid = widget.isMe ? uid : widget.profile.id;
    final key = dmPairKey(uid, peerUid);
    final ref = chatMsgsRef(key).push();
    final instanceId = newGiftInstanceId(uid);
    final now = DateTime.now();
    var spent = false;
    var msgWritten = false;
    var invWritten = false;
    // 1) Списываем SCoin (атомарно, только свои средства).
    final ok = await SCoin.spend(uid, def.cost);
    if (!ok) {
      if (mounted) {
        final b = await SCoin.balance(uid);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(b < def.cost
                    ? 'Недостаточно SCoin: нужно ${def.cost}, у вас $b'
                    : 'Не удалось списать ${def.cost} SCoin (проверьте подтверждение аккаунта и подключение)')),
          );
        }
      }
      return;
    }
    spent = true;
    try {
      // 2) Каноническое сообщение-подарок (веб + мобильные поля).
      await ref.set({
        'id': ref.key,
        'sender_id': uid,
        'receiver_id': peerUid,
        ...canonicalGiftMessageFields(def, instanceId),
        'created_at': now.toIso8601String(),
        'created_at_ms': now.millisecondsSinceEpoch,
        'status': 'sent',
      });
      msgWritten = true;
      // 3) Подарок в инвентарь получателя (создание разрешено правилами).
      await FirebaseDatabase.instance
          .ref('user_gifts/$peerUid/$instanceId')
          .set(canonicalGiftInventoryRecord(
        def,
        instanceId,
        fromId: uid,
        fromName: FirebaseAuth.instance.currentUser?.displayName ??
            FirebaseAuth.instance.currentUser?.email ??
            'User',
      ));
      invWritten = true;
    } catch (e) {
      if (!invWritten) {
        if (msgWritten) {
          try {
            await ref.remove();
          } catch (_) {}
        }
        if (spent) {
          var res = -1;
          for (var i = 0; i < 3 && res == -1; i++) {
            res = await SCoin.claimCredit(
                uid, def.cost, 'gift_refund_$instanceId');
            if (res == -1) {
              await Future.delayed(const Duration(milliseconds: 180));
            }
          }
          if (res == -1 && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text(
                    'Не удалось вернуть SCoin — проверьте баланс позже')));
          }
        }
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
        }
        return;
      }
    }
    try {
      await ChatListSync.ensureIndexed(
        myUid: uid,
        chatKey: key,
        peerUid: peerUid,
      );
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Подарок отправлен: ${def.emoji} ${def.title}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final avUrl = widget.isMe
        ? (_localAvatarPath != null
            ? _localAvatarPath
            : (avatarC.text.trim().isEmpty
                ? p.avatarUrl
                : avatarC.text.trim()))
        : p.avatarUrl;
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          SliverAppBar(
            expandedHeight: 260,
            pinned: true,
            stretch: true,
            elevation: 0,
            backgroundColor: themeCtrl.panel,
            flexibleSpace: FlexibleSpaceBar(
              stretchModes: const [
                StretchMode.zoomBackground,
                StretchMode.blurBackground,
                StretchMode.fadeTitle,
              ],
              collapseMode: CollapseMode.parallax,
              centerTitle: true,
              title: Text(
                p.displayName,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: themeCtrl.text,
                  shadows: const [
                    Shadow(color: Colors.black26, blurRadius: 6)
                  ],
                ),
              ),
              background: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          p.colorValue.withValues(alpha: 0.95),
                          SLineColors.accentA,
                          SLineColors.accentB,
                        ],
                      ),
                    ),
                  ),
                  // большой аватар с параллаксом при скролле
                  Align(
                    alignment: const Alignment(0, 0.15),
                    child: GestureDetector(
                      onTap: () {
                        final u = (avUrl ?? '').trim();
                        if (u.isEmpty) return;
                        Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) =>
                              _MediaViewerPage(url: u, isVideo: false),
                        ));
                      },
                      child: Hero(
                        tag: 'profile_av_${p.id}',
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.85),
                                width: 3),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.25),
                                blurRadius: 18,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: _Avatar(
                              name: p.displayName,
                              color: p.colorValue,
                              url: avUrl,
                              size: 112),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              if (widget.isMe)
                IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () {}),
            ],
          ),
          // Контент профиля
          SliverToBoxAdapter(
            child: Column(children: [
              const SizedBox(height: 12),
              Text(p.displayName,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: themeCtrl.text)),
              if (p.username.isNotEmpty)
                Text('@${p.username}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 14, color: themeCtrl.muted)),
              const SizedBox(height: 16),
              if (widget.isMe) ...[
                  // Свой профиль: подарок себе (в «Избранное» и в инвентарь).
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _ProfileActionChip(
                          icon: Icons.card_giftcard_rounded,
                          label: 'Подарить себе',
                          onTap: _sendGiftFromProfile,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              if (!widget.isMe) ...[
                  // Кнопки как в Telegram: круглые иконки с подписями
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _ProfileActionChip(
                          icon: Icons.call_rounded,
                          label: 'Звонок',
                          onTap: () => _startCall(audioOnly: true),
                        ),
                        const SizedBox(width: 30),
                        _ProfileActionChip(
                          icon: Icons.videocam_rounded,
                          label: 'Видео',
                          onTap: () => _startCall(audioOnly: false),
                        ),
                        const SizedBox(width: 30),
                        _ProfileActionChip(
                          icon: Icons.more_horiz_rounded,
                          label: 'Ещё',
                          onTap: () {
                            showModalBottomSheet(
                              context: context,
                              backgroundColor: themeCtrl.panel,
                              shape: const RoundedRectangleBorder(
                                borderRadius: BorderRadius.vertical(
                                    top: Radius.circular(18)),
                              ),
                              builder: (ctx) => SafeArea(
                                  child: Wrap(children: [
                                    ListTile(
                                      leading: const Icon(Icons.chat),
                                      title: const Text('Написать'),
                                      onTap: () {
                                        Navigator.pop(ctx);
                                        final key = dmPairKey(
                                            widget.user.uid, p.id);
                                        Navigator.of(context)
                                            .pushReplacement(
                                                MaterialPageRoute(
                                                    builder: (_) =>
                                                        ChatScreen(
                                                          user: widget.user,
                                                          peer: p,
                                                          chatKey: key,
                                                          myProfile: null,
                                                        )));
                                      },
                                    ),
                                    ListTile(
                                      leading: const Icon(Icons.card_giftcard),
                                      title: const Text('Подарок'),
                                      onTap: () {
                                        Navigator.pop(ctx);
                                        _sendGiftFromProfile();
                                      },
                                    ),
                                    if (!isContact)
                                      ListTile(
                                        leading: const Icon(Icons.person_add),
                                        title: const Text('В контакты'),
                                        onTap: () {
                                          Navigator.pop(ctx);
                                          _addContact();
                                        },
                                      ),
                                    ListTile(
                                      leading: const Icon(Icons.block,
                                          color: SLineColors.danger),
                                      title: const Text('Заблокировать',
                                          style: TextStyle(
                                              color: SLineColors.danger)),
                                      onTap: () => Navigator.pop(ctx),
                                    ),
                                  ]),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: () {
                          final key = dmPairKey(widget.user.uid, p.id);
                          Navigator.of(context).pushReplacement(
                              MaterialPageRoute(
                                  builder: (_) => ChatScreen(
                                        user: widget.user,
                                        peer: p,
                                        chatKey: key,
                                        myProfile: null,
                                      )));
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: SLineColors.accentA,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        child: const Text('Написать',
                            style: TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 16)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (!isContact)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: OutlinedButton.icon(
                          onPressed: _addContact,
                          icon: const Icon(Icons.person_add_alt_1),
                          label: const Text('В контакты'),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                          ),
                        ),
                      ),
                    ),
                ],
                // Info block
                const _TgSectionLabel('Информация'),
                _TgCard(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (p.username.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 2),
                            child: Text('Имя пользователя',
                                style: TextStyle(
                                    fontSize: 12.5, color: themeCtrl.muted)),
                          ),
                          Text('@${p.username}',
                              style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: themeCtrl.text)),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child:
                                Divider(height: 1, color: themeCtrl.line),
                          ),
                        ],
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 2),
                          child: Text('О себе',
                              style: TextStyle(
                                  fontSize: 12.5, color: themeCtrl.muted)),
                        ),
                        if (widget.isMe)
                          TextField(
                            controller: bioC,
                            decoration: InputDecoration(
                              hintText: 'Не указано',
                              hintStyle: TextStyle(color: themeCtrl.muted),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 6),
                            ),
                            maxLines: 3,
                            style: TextStyle(
                                fontSize: 15, color: themeCtrl.text),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.only(top: 2, bottom: 10),
                            child: Text(
                              (p.bio ?? '').isEmpty ? 'Не указано' : p.bio!,
                              style: TextStyle(
                                  fontSize: 15,
                                  color: (p.bio ?? '').isEmpty
                                      ? themeCtrl.muted
                                      : themeCtrl.text),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                // Tabs: Медиа | Файлы | Подарки
                _ProfileMediaGiftsTabs(
                  profileId: p.id,
                  myUid: widget.user.uid,
                ),
                if (widget.isMe) ...[
                  const _TgSectionLabel('Редактировать профиль'),
                  _TgCard(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextButton.icon(
                            onPressed: _pickAvatar,
                            icon: const Icon(Icons.photo_library_outlined),
                            label: const Text('Аватар из галереи'),
                          ),
                          const SizedBox(height: 4),
                          TextField(
                              controller: nameC,
                              decoration: const InputDecoration(
                                  labelText: 'Имя')),
                          const SizedBox(height: 12),
                          TextField(
                              controller: avatarC,
                              decoration: const InputDecoration(
                                  labelText: 'URL аватарки',
                                  hintText: 'https://...'),
                              onChanged: (_) => setState(() {})),
                          const SizedBox(height: 16),
                          SizedBox(
                            height: 48,
                            child: ElevatedButton(
                              onPressed: saving ? null : _save,
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: SLineColors.accentA,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(12))),
                              child: saving
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white))
                                  : const Text('Сохранить'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 48),
              ]),
          ),
        ],
      ),
    );
  }
}

class _ProfileActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ProfileActionChip(
      {required this.icon, required this.label, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: SLineColors.accentA.withValues(alpha: 0.12),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 46,
              height: 46,
              child: Icon(icon, color: SLineColors.accentA, size: 22),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: SLineColors.accentA)),
      ],
    );
  }
}

/// Вкладки профиля: Медиа / Файлы / Подарки (как на вебе)
class _ProfileMediaGiftsTabs extends StatefulWidget {
  final String profileId;
  final String myUid;
  const _ProfileMediaGiftsTabs(
      {required this.profileId, required this.myUid});
  @override
  State<_ProfileMediaGiftsTabs> createState() =>
      _ProfileMediaGiftsTabsState();
}

class _ProfileMediaGiftsTabsState extends State<_ProfileMediaGiftsTabs> {
  int tab = 0;
  List<Map<String, dynamic>> gifts = [];
  bool loadingGifts = true;

  @override
  void initState() {
    super.initState();
    _loadGifts();
  }

  static int _giftTimeMs(Map<String, dynamic> g) {
    for (final k in const ['created_at_ms', 'created_at', 'createdAt']) {
      final v = g[k];
      if (v is num) return v.toInt();
      if (v is String) {
        final n = int.tryParse(v);
        if (n != null) return n > 1000000000000 ? n : n * 1000;
        final dt = DateTime.tryParse(v);
        if (dt != null) return dt.millisecondsSinceEpoch;
      }
    }
    return 0;
  }

  Future<void> _loadGifts() async {
    if (mounted) setState(() => loadingGifts = true);
    try {
      final snap = await FirebaseDatabase.instance
          .ref('user_gifts/${widget.profileId}')
          .get();
      final list = <Map<String, dynamic>>[];
      if (snap.exists && snap.value is Map) {
        final map = Map<String, dynamic>.from(snap.value as Map);
        for (final e in map.entries) {
          if (e.value is Map) {
            final g = Map<String, dynamic>.from(e.value as Map);
            g['id'] = e.key;
            list.add(g);
          }
        }
      }
      list.sort((a, b) => _giftTimeMs(b).compareTo(_giftTimeMs(a)));
      if (mounted) {
        setState(() {
          gifts = list;
          loadingGifts = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => loadingGifts = false);
    }
  }

  Future<void> _manageGift(Map<String, dynamic> g) async {
    final instanceId = (g['id'] ?? '').toString();
    final info = giftInfoFromInventoryRecord(instanceId, g);
    final visible = g['visible'] != false;
    final act = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${info.emoji} ${info.title}'),
        content: Text(
            'Продать системе за ${info.refund} SCoin (подарок исчезнет из профиля) '
            'или ${visible ? 'скрыть' : 'показать'} в профиле?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Отмена')),
          TextButton(
              onPressed: () => Navigator.pop(d, 'hide'),
              child: Text(visible ? 'Скрыть' : 'Показать')),
          TextButton(
              onPressed: () => Navigator.pop(d, 'sell'),
              child: Text('Продать ${info.refund} SCoin')),
        ],
      ),
    );
    if (act == 'sell') {
      final refund = await sellOwnedGiftMobile(widget.myUid, instanceId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(refund == null
              ? 'Не удалось продать подарок (возможно, он уже продан)'
              : 'Продано за $refund SCoin')));
      await _loadGifts();
    } else if (act == 'hide') {
      try {
        await FirebaseDatabase.instance
            .ref('user_gifts/${widget.myUid}/$instanceId/visible')
            .set(!visible);
      } catch (_) {}
      await _loadGifts();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMine = widget.profileId == widget.myUid;
    final visibleGifts = isMine
        ? gifts
        : gifts.where((g) => g['visible'] != false).toList(growable: false);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => tab = i),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: tab == i
                              ? SLineColors.accentA
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Text(
                      i == 0
                          ? 'Медиа'
                          : i == 1
                              ? 'Файлы'
                              : 'Подарки 🎁',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontWeight:
                            tab == i ? FontWeight.w700 : FontWeight.w500,
                        color: tab == i ? themeCtrl.text : themeCtrl.muted,
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
        if (tab == 0)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Общие медиа появятся здесь',
                textAlign: TextAlign.center,
                style: TextStyle(color: themeCtrl.muted)),
          )
        else if (tab == 1)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Общие файлы появятся здесь',
                textAlign: TextAlign.center,
                style: TextStyle(color: themeCtrl.muted)),
          )
        else
          loadingGifts
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2)))
              : visibleGifts.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Пока нет подарков',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: themeCtrl.muted)),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(12),
                      child: GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: visibleGifts.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.92,
                        ),
                        itemBuilder: (_, i) {
                          final g = visibleGifts[i];
                          final instanceId = (g['id'] ?? '').toString();
                          final info =
                              giftInfoFromInventoryRecord(instanceId, g);
                          final hidden = g['visible'] == false;
                          return Opacity(
                            opacity: hidden ? 0.48 : 1,
                            child: InkWell(
                              onTap: isMine ? () => _manageGift(g) : null,
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: themeCtrl.input,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: info.collectible
                                        ? SLineColors.accentA
                                            .withValues(alpha: 0.45)
                                        : themeCtrl.line,
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(info.emoji,
                                        style: const TextStyle(fontSize: 32)),
                                    const SizedBox(height: 4),
                                    Text(info.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: themeCtrl.text)),
                                    const SizedBox(height: 2),
                                    Text(
                                      hidden
                                          ? 'скрыт'
                                          : '${info.refund} SCoin',
                                      style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: themeCtrl.muted),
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
    );
  }
}

class _GiftPickerSheet extends StatefulWidget {
  final String uid;
  const _GiftPickerSheet({required this.uid});
  @override
  State<_GiftPickerSheet> createState() => _GiftPickerSheetState();
}

class _GiftPickerSheetState extends State<_GiftPickerSheet> {
  int bal = 0;
  int tab = 0;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await SCoin.ensureStarter(widget.uid);
    final b = await SCoin.balance(widget.uid);
    if (mounted) {
      setState(() {
        bal = b;
        loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = tab == 0 ? SLineGifts.regular : SLineGifts.collectible;
    final maxH = MediaQuery.of(context).size.height * 0.72;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: themeCtrl.muted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Text('Подарок',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: themeCtrl.text)),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: SLineColors.accentA.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text('$bal SCoin',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: SLineColors.accentA)),
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: _tabBtn('Обычные', 0)),
              const SizedBox(width: 8),
              Expanded(child: _tabBtn('Коллекционные', 1)),
            ]),
            const SizedBox(height: 10),
            if (loading)
              const Padding(
                padding: EdgeInsets.all(28),
                child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else
              Flexible(
                child: GridView.builder(
                  shrinkWrap: true,
                  itemCount: items.length,
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.86,
                  ),
                  itemBuilder: (_, i) {
                    final g = items[i];
                    final can = bal >= g.cost;
                    return InkWell(
                      onTap: () {
                        if (!can) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content: Text(
                                    'Нужно ${g.cost} SCoin, у вас $bal')),
                          );
                          return;
                        }
                        Navigator.pop(context, g.id);
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        decoration: BoxDecoration(
                          color: themeCtrl.input,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: g.collectible
                                ? SLineColors.accentA
                                    .withValues(alpha: can ? 0.6 : 0.25)
                                : (can
                                    ? themeCtrl.line
                                    : themeCtrl.muted.withValues(alpha: 0.3)),
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(g.emoji,
                                style: const TextStyle(fontSize: 28)),
                            const SizedBox(height: 2),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: Text(g.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: themeCtrl.text)),
                            ),
                            const SizedBox(height: 2),
                            Text('${g.cost} SCoin',
                                style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: can
                                        ? SLineColors.accentA
                                        : themeCtrl.muted)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _tabBtn(String label, int idx) {
    final on = tab == idx;
    return InkWell(
      onTap: () => setState(() => tab = idx),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on
              ? SLineColors.accentA.withValues(alpha: 0.16)
              : themeCtrl.input,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: on ? SLineColors.accentA : themeCtrl.line),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: on ? SLineColors.accentA : themeCtrl.muted)),
      ),
    );
  }
}

// ── chat ────────────────────────────────────────────────────
/// Планшет: двухпанельная раскладка (список слева + выбранный раздел справа).
class _SLineTabletSplit extends StatelessWidget {
  final Widget list;
  final Widget right;
  const _SLineTabletSplit({required this.list, required this.right});
  @override
  Widget build(BuildContext context) {
    final listW = slineTabletListWidth(MediaQuery.sizeOf(context));
    return AnimatedBuilder(
      animation: themeCtrl,
      builder: (_, __) => Row(
        children: [
          SizedBox(
            width: listW,
            child: Material(color: themeCtrl.bg, child: list),
          ),
          VerticalDivider(
            width: 1,
            thickness: 1,
            color: themeCtrl.muted.withValues(alpha: 0.2),
          ),
          Expanded(
            child: ClipRect(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [
                    ...previous,
                    if (current != null) current,
                  ],
                ),
                transitionBuilder: (child, anim) {
                  final slide = Tween<Offset>(
                    begin: const Offset(0.03, 0),
                    end: Offset.zero,
                  ).animate(anim);
                  return FadeTransition(
                    opacity: anim,
                    child: SlideTransition(position: slide, child: child),
                  );
                },
                child: right,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Что открыто в правой панели планшета (контакты/настройки/поиск).
class _SLineTabletTarget {
  final String kind; // dm | saved | group | channel | profile
  final String chatKey;
  final Profile? peer;
  final String? entityIdHint;
  const _SLineTabletTarget({
    required this.kind,
    this.chatKey = '',
    this.peer,
    this.entityIdHint,
  });
  bool get isProfile => kind == 'profile';

  factory _SLineTabletTarget.dm(Profile p, String myUid) {
    if (p.isSaved || p.id == myUid) {
      return _SLineTabletTarget(
        kind: 'saved',
        chatKey: dmPairKey(myUid, myUid),
        peer: Profile.saved(myUid),
        entityIdHint: myUid,
      );
    }
    return _SLineTabletTarget(
      kind: 'dm',
      chatKey: dmPairKey(myUid, p.id),
      peer: p,
      entityIdHint: p.id,
    );
  }

  factory _SLineTabletTarget.entity(SlEntityInfo info) => _SLineTabletTarget(
        kind: info.kind,
        chatKey: info.chatKey,
        peer: info.toProfile(),
        entityIdHint: info.id,
      );

  factory _SLineTabletTarget.profile(Profile p) =>
      _SLineTabletTarget(kind: 'profile', peer: p);
}

/// Планшет: правая панель без выбранного элемента.
class _TabletEmptyPane extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  const _TabletEmptyPane({
    super.key,
    this.title = 'Выберите чат',
    this.subtitle =
        'Список чатов всегда слева — выберите собеседника,\nгруппу или канал',
    this.icon = Icons.chat_bubble_outline_rounded,
  });
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: themeCtrl,
      builder: (_, __) {
        final light = themeCtrl.light;
        return ColoredBox(
          color: themeCtrl.bg,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 92,
                    height: 92,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: light
                            ? const [Color(0xFFE3F2FD), Color(0xFFD2E8FA)]
                            : const [Color(0xFF1C2C3E), Color(0xFF142030)],
                      ),
                    ),
                    child: Icon(
                      icon,
                      size: 38,
                      color: SLineColors.accentA.withValues(alpha: 0.9),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: themeCtrl.text,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.4,
                      color: themeCtrl.muted,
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

/// Планшет: правая панель для чата/группы/канала. Определяет тип сущности
/// через slResolveEntity (важно для веб-каналов с ключом g_...) и открывает
/// ChannelScreen или ChatScreen во встроенном режиме.
class _TabletChatPane extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  final String chatKey;
  final Profile? peer;
  final String? kindHint; // dm | saved | group | channel
  final String? entityIdHint;
  const _TabletChatPane({
    super.key,
    required this.user,
    this.myProfile,
    required this.chatKey,
    this.peer,
    this.kindHint,
    this.entityIdHint,
  });
  @override
  State<_TabletChatPane> createState() => _TabletChatPaneState();
}

class _TabletChatPaneState extends State<_TabletChatPane> {
  String? _kind;
  Profile? _peer;
  SlEntityInfo? _info;
  bool _resolving = false;

  bool get _looksEntity {
    final k = widget.chatKey;
    return k.startsWith('c_') ||
        k.startsWith('g_') ||
        widget.kindHint == 'channel' ||
        widget.kindHint == 'group';
  }

  @override
  void initState() {
    super.initState();
    _kind = widget.kindHint;
    _peer = widget.peer;
    if (_looksEntity) {
      if (_kind == null) _resolving = true;
      _resolve();
    } else {
      _kind ??= (widget.peer?.isSaved ?? false) ? 'saved' : 'dm';
    }
  }

  Future<void> _resolve() async {
    final info = await slResolveEntity(widget.chatKey,
        entityIdHint: widget.entityIdHint ?? widget.peer?.id);
    if (!mounted) return;
    setState(() {
      _resolving = false;
      if (info != null) {
        _info = info;
        _kind = info.kind;
        _peer = info.toProfile();
      } else {
        _kind ??= widget.chatKey.startsWith('c_')
            ? 'channel'
            : (widget.chatKey.startsWith('g_') ? 'group' : null);
        _kind ??= (widget.peer?.isSaved ?? false) ? 'saved' : 'dm';
        _peer ??= Profile(
          id: widget.chatKey,
          firstName:
              _kind == 'channel' ? 'Канал' : (_kind == 'group' ? 'Группа' : 'User'),
          username:
              _kind == 'channel' ? 'channel' : (_kind == 'group' ? 'group' : ''),
          color: '#6D5DF6',
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_resolving && _kind == null) {
      return AnimatedBuilder(
        animation: themeCtrl,
        builder: (_, __) => ColoredBox(
          color: themeCtrl.bg,
          child: const Center(
            child: SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }
    final kind = _kind ?? 'dm';
    final peer = _peer ?? widget.peer;
    if (kind == 'channel') {
      final id = _info?.id ??
          (widget.entityIdHint != null && widget.entityIdHint!.isNotEmpty
              ? widget.entityIdHint!
              : (widget.chatKey.startsWith('c_') ||
                      widget.chatKey.startsWith('g_')
                  ? widget.chatKey.substring(2)
                  : widget.chatKey));
      return _TabletChannelPane(
        user: widget.user,
        chatKey: widget.chatKey,
        channelId: id,
        fallbackName: peer?.displayName ?? 'Канал',
        avatarUrl: peer?.avatarUrl,
      );
    }
    final p = kind == 'saved'
        ? Profile.saved(widget.user.uid)
        : (peer ??
            Profile(
                id: widget.chatKey,
                firstName: 'User',
                username: 'user'));
    return ChatScreen(
      user: widget.user,
      peer: p,
      chatKey: widget.chatKey,
      myProfile: widget.myProfile,
      embedded: true,
    );
  }
}

/// Планшет: правая панель канала — подгружает данные канала и открывает
/// ChannelScreen во встроенном режиме (без кнопки «назад» и свайпа).
class _TabletChannelPane extends StatefulWidget {
  final User user;
  final String channelId;
  final String chatKey;
  final String fallbackName;
  final String? avatarUrl;
  const _TabletChannelPane({
    super.key,
    required this.user,
    required this.channelId,
    required this.chatKey,
    required this.fallbackName,
    this.avatarUrl,
  });
  @override
  State<_TabletChannelPane> createState() => _TabletChannelPaneState();
}

class _TabletChannelPaneState extends State<_TabletChannelPane> {
  bool _loading = true;
  bool _isAdmin = false;
  bool _isPublic = true;
  String _name = '';
  String _slug = '';
  String _desc = '';
  String? _avatar;
  String _entityId = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var isAdmin = false;
    var isPublic = true;
    var slug = '';
    var desc = '';
    var name = widget.fallbackName;
    var avatar = widget.avatarUrl;
    var entityId = widget.channelId;
    try {
      final info = await slResolveEntity(widget.chatKey,
              entityIdHint: widget.channelId)
          .timeout(const Duration(seconds: 10));
      if (info != null) {
        if (info.id.isNotEmpty) entityId = info.id;
        isAdmin = info.adminId == widget.user.uid ||
            info.ownerId == widget.user.uid;
        slug = info.slug;
        desc = info.description;
        isPublic = info.isPublic;
        if (info.name.trim().isNotEmpty) name = info.name;
        if (info.avatarUrl != null && info.avatarUrl!.trim().isNotEmpty) {
          avatar = info.avatarUrl;
        }
      } else {
        final id = widget.channelId;
        try {
          final cs = await FirebaseDatabase.instance
              .ref('channels/$id')
              .get()
              .timeout(const Duration(seconds: 8));
          if (cs.exists && cs.value is Map) {
            final d = Map<String, dynamic>.from(cs.value as Map);
            isAdmin = (d['admin_id'] ?? d['owner_id'] ?? '').toString() ==
                widget.user.uid;
            slug = (d['slug'] ?? d['username'] ?? '').toString();
            desc = (d['description'] ?? '').toString();
            isPublic = d['public'] != false && d['is_public'] != false;
            final n = (d['name'] ?? d['title'] ?? '').toString().trim();
            if (n.isNotEmpty) name = n;
            final av =
                (d['avatar_url'] ?? d['avatar'] ?? '').toString().trim();
            if (av.isNotEmpty) avatar = av;
          }
        } catch (_) {}
      }
      try {
        final ms = await FirebaseDatabase.instance
            .ref('channel_members/$entityId/${widget.user.uid}')
            .get()
            .timeout(const Duration(seconds: 6));
        if (ms.exists && ms.value is Map) {
          final role = (ms.value as Map)['role']?.toString() ?? '';
          if (role == 'admin' || role == 'owner') isAdmin = true;
        }
      } catch (_) {}
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _loading = false;
      _isAdmin = isAdmin;
      _isPublic = isPublic;
      _slug = slug;
      _desc = desc;
      _name = name.isNotEmpty ? name : widget.fallbackName;
      _avatar = avatar;
      _entityId = entityId;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return AnimatedBuilder(
        animation: themeCtrl,
        builder: (_, __) => ColoredBox(
          color: themeCtrl.bg,
          child: const Center(
            child: SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }
    return ChannelScreen(
      user: widget.user,
      channelId: _entityId.isNotEmpty ? _entityId : widget.channelId,
      chatKey: widget.chatKey,
      channelName: _name,
      avatarUrl: _avatar,
      description: _desc,
      isAdmin: _isAdmin,
      isPublic: _isPublic,
      slug: _slug,
      embedded: true,
    );
  }
}

class ChatScreen extends StatefulWidget {
  final User user;
  final Profile peer;
  final String chatKey;
  final Profile? myProfile;
  /// Встроенный режим (правая панель планшета): без кнопки «назад» и
  /// свайпа-закрытия всего чата.
  final bool embedded;
  const ChatScreen(
      {super.key,
      required this.user,
      required this.peer,
      required this.chatKey,
      this.myProfile,
      this.embedded = false});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final msgCtrl = TextEditingController();
  final scrollCtrl = ScrollController();
  final _msgFocus = FocusNode();
  List<ChatMessage> messages = [];
  final List<ChatMessage> pendingLocal = [];
  StreamSubscription? sub;
  StreamSubscription? typingSub;
  bool sending = false;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _uploadSnack;
  bool recording = false;
  bool recordingLocked = false;
  bool recordingCancelZone = false;
  bool peerTyping = false;
  bool hasText = false;
  /// false = голосовое, true = кружок (как на вебе)
  bool circleMode = false;
  Offset _recDrag = Offset.zero;
  DateTime? _recStartedAt;
  Timer? _recTick;
  int _recSeconds = 0;
  /// Кружок записывается В чате (оверлей), не на отдельной странице
  CameraController? _circleCam;
  bool _circleCamReady = false;
  /// Инвалидирует незавершённый async-старт камеры (анти-race dispose)
  int _circleSession = 0;
  /// Непрерывный жест микрофона/кружка (Pointer, не LongPress)
  int? _micPointer;
  Offset _micOrigin = Offset.zero;
  Timer? _micHoldTimer;
  bool _micHoldStarted = false;
  ChatMessage? replyTo;
  String? _highlightMsgId;
  /// Режим выделения сообщений (как в TG: long-press = select, tap = menu)
  bool _selecting = false;
  final Set<String> _selectedMsgIds = {};
  final Map<String, GlobalKey> _msgKeys = {};
  /// Разрешённая сущность группы/канала для этого чата (веб-ключи g_...).
  SlEntityInfo? _entityInfo;
  /// Кэш профилей авторов сообщений в группе (аватар + имя у входящих).
  final Map<String, Profile> _senderProfiles = {};
  final Set<String> _senderLoading = {};
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  String? playingId;
  Timer? _typingDebounce;
  Timer? _typingClear;
  bool showScrollDown = false;
  bool isContact = true;
  bool contactBannerDismissed = false;
  /// не показывать «Нет сообщений» пока не пришёл первый снимок из Firebase
  bool msgsReady = false;
  /// Свайп всего чата вправо → назад к списку (как в TG)
  double _pageDx = 0;
  /// Свои стикеры (набор), не отправляются сразу
  final List<String> myStickers = [];

  // стикеры-картинки (открытые CDN)
  static const stickerUrls = [
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f600.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f602.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/2764.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f525.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f44d.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f389.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f60e.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f914.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f44b.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f4af.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f680.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/2728.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f62d.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f64f.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f4aa.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f3af.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f921.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f92a.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f970.png',
    'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f60d.png',
  ];

  @override
  bool _isBotChat = false;
  bool _botStarted = true; // non-bots always "started"
  bool _botStartLoading = false;

  void initState() {
    super.initState();
    msgCtrl.addListener(_onComposeChanged);
    _loadDraft();
    _initBotChat();
    scrollCtrl.addListener(() {
      if (!scrollCtrl.hasClients) return;
      final max = scrollCtrl.position.maxScrollExtent;
      final show = max > 200 && (max - scrollCtrl.offset) > 280;
      if (show != showScrollDown && mounted) {
        setState(() => showScrollDown = show);
      }
    });
    _checkContact();
    _resolveEntity();
    sub = chatMsgsRef(widget.chatKey).limitToLast(200).onValue.listen((ev) {
      final list = <ChatMessage>[];
      if (ev.snapshot.exists && ev.snapshot.value is Map) {
        for (final e
            in Map<String, dynamic>.from(ev.snapshot.value as Map).entries) {
          if (e.value is Map) {
            list.add(ChatMessage.fromMap(
                e.key, Map<String, dynamic>.from(e.value as Map)));
          }
        }
      }
      list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      if (mounted) {
        final atBottom = !scrollCtrl.hasClients ||
            (scrollCtrl.position.maxScrollExtent - scrollCtrl.offset) < 120;
        setState(() {
          messages = list;
          msgsReady = true;
        });
        _ensureSenderProfiles(list);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (scrollCtrl.hasClients && atBottom) {
            scrollCtrl.jumpTo(scrollCtrl.position.maxScrollExtent);
          }
        });
      }
    }, onError: (e) {
      if (mounted) {
        setState(() => msgsReady = true);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
      }
    });
    if (!widget.peer.isSaved) {
      typingSub = FirebaseDatabase.instance
          .ref('typing/${widget.chatKey}/${widget.peer.id}')
          .onValue
          .listen((ev) {
        final v = ev.snapshot.value;
        final on = v == true ||
            (v is Map &&
                (v['at'] is int) &&
                DateTime.now().millisecondsSinceEpoch - (v['at'] as int) <
                    4000);
        if (mounted) setState(() => peerTyping = on);
      });
    }
  }

  Timer? _draftDebounce;

  Future<void> _loadDraft() async {
    try {
      final snap = await FirebaseDatabase.instance
          .ref('drafts/${widget.user.uid}/${widget.chatKey}')
          .get();
      if (!snap.exists || !mounted) return;
      String text = '';
      final v = snap.value;
      if (v is String) {
        text = v;
      } else if (v is Map) {
        text = (v['text'] ?? v['content'] ?? '').toString();
      }
      if (text.isNotEmpty && msgCtrl.text.isEmpty) {
        msgCtrl.text = text;
        msgCtrl.selection = TextSelection.collapsed(offset: text.length);
        setState(() => hasText = true);
      }
    } catch (_) {}
  }

  Future<void> _saveDraft(String text) async {
    try {
      final ref = FirebaseDatabase.instance
          .ref('drafts/${widget.user.uid}/${widget.chatKey}');
      final t = text.trim();
      if (t.isEmpty) {
        await ref.remove();
      } else {
        await ref.set({
          'text': text,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        });
      }
    } catch (_) {}
  }

  void _onComposeChanged() {
    final t = msgCtrl.text.trim().isNotEmpty;
    if (t != hasText && mounted) setState(() => hasText = t);
    // Черновик: синхронизация между веб и приложением
    _draftDebounce?.cancel();
    _draftDebounce = Timer(const Duration(milliseconds: 600), () {
      _saveDraft(msgCtrl.text);
    });
    if (widget.peer.isSaved) return;
    _typingDebounce?.cancel();
    _typingDebounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        await FirebaseDatabase.instance
            .ref('typing/${widget.chatKey}/${widget.user.uid}')
            .set({
          'at': DateTime.now().millisecondsSinceEpoch,
          'on': true,
        });
      } catch (_) {}
    });
    _typingClear?.cancel();
    _typingClear = Timer(const Duration(seconds: 3), () async {
      try {
        await FirebaseDatabase.instance
            .ref('typing/${widget.chatKey}/${widget.user.uid}')
            .remove();
      } catch (_) {}
    });
  }

  Future<bool> _send({
    required String type,
    String content = '',
    String? fileUrl,
    GiftDef? gift,
  }) async {
    if (sending) return false;
    setState(() => sending = true);
    DatabaseReference? msgRef;
    var spent = false;
    var messageWritten = false;
    var inventoryWritten = false;
    GiftDef? giftDef;
    String? giftInstance;
    final recipientUid =
        widget.peer.isSaved ? widget.user.uid : widget.peer.id;
    try {
      final replyTarget = replyTo;
      var text = content;
      String? replyPreviewOut;
      String effectiveType = type;
      if (replyTarget != null) {
        final prevGift = replyTarget.gift;
        final prev = replyTarget.content.isEmpty
            ? replyTarget.type
            : replyTarget.content;
        final previewSrc = prevGift != null
            ? '${prevGift.emoji} ${prevGift.title}'
            : prev;
        final short =
            previewSrc.length > 60 ? '${previewSrc.substring(0, 60)}…' : previewSrc;
        replyPreviewOut = short.isEmpty ? 'Сообщение' : short;
        // Для старых клиентов дублируем ответ префиксом в тексте (только текст)
        if (type == 'text') {
          text = '↪ #${replyTarget.id}|$short\n$text';
        }
      }
      if (gift != null) {
        // Личные чаты и «Избранное» (подарок себе) — можно; группы/каналы — нет.
        if (_isGroupOrChannel) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Подарки доступны только в личных чатах')));
          }
          return false;
        }
        giftDef = SLineGifts.byId(gift.id) ?? gift;
        effectiveType = 'gift';
        giftInstance = newGiftInstanceId(widget.user.uid);
        text = encodeGiftText(giftDef, giftInstance);
        final spentOk = await SCoin.spend(widget.user.uid, giftDef.cost);
        if (!spentOk) {
          if (mounted) {
            final b = await SCoin.balance(widget.user.uid);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(b < giftDef.cost
                      ? 'Недостаточно SCoin: нужно ${giftDef.cost}, у вас $b'
                      : 'Не удалось списать ${giftDef.cost} SCoin (проверьте подтверждение аккаунта и подключение)')));
            }
          }
          return false;
        }
        spent = true;
      }
      final ref = chatMsgsRef(widget.chatKey).push();
      msgRef = ref;
      final now = DateTime.now();
      final senderName = widget.myProfile?.displayName ??
          FirebaseAuth.instance.currentUser?.displayName ??
          widget.user.email ??
          'User';
      final giftFields = giftDef != null && giftInstance != null
          ? canonicalGiftMessageFields(giftDef, giftInstance)
          : null;
      final payload = <String, dynamic>{
        'id': ref.key,
        'sender_id': widget.user.uid,
        'receiver_id': recipientUid,
        'content': text,
        'text': text,
        'type': effectiveType,
        'file_url':
            giftFields != null ? giftFields['file_url'] : fileUrl,
        if (giftFields != null) ...{
          'media_url': giftFields['media_url'],
          'gift_id': giftFields['gift_id'],
          'gift_emoji': giftFields['gift_emoji'],
          'gift_title': giftFields['gift_title'],
          'gift_name': giftDef!.title,
          'gift_cost': giftFields['gift_cost'],
          'gift_price': giftDef.cost,
          'gift_sell': giftDef.refund,
          'gift_collectible': giftFields['gift_collectible'],
          'gift_instance': giftFields['gift_instance'],
        },
        'created_at': now.toIso8601String(),
        'created_at_ms': now.millisecondsSinceEpoch,
        'status': 'sent',
        if (replyTarget != null) 'reply_to': replyTarget.id,
        if (replyTarget != null) 'reply_text': replyPreviewOut,
      };
      await ref.set(payload);
      messageWritten = true;
      // Сначала сообщение, затем инвентарь получателя: при ошибке записи
      // подарка сообщение можно удалить (своё), а SCoin вернуть.
      if (giftDef != null && giftInstance != null) {
        await FirebaseDatabase.instance
            .ref('user_gifts/$recipientUid/$giftInstance')
            .set(canonicalGiftInventoryRecord(
          giftDef,
          giftInstance,
          fromId: widget.user.uid,
          fromName: senderName,
        ));
        inventoryWritten = true;
      }
      // Если пишем боту — inbox для Python API + автоответ команд конструктора
      if (_isBotChat && effectiveType == 'text' && text.trim().isNotEmpty) {
        try {
          final botId = widget.peer.id;
          final updateId = now.millisecondsSinceEpoch;
          await FirebaseDatabase.instance
              .ref('bot_inbox/$botId/$updateId')
              .set({
            'update_id': updateId,
            'message_id': ref.key,
            'from_id': widget.user.uid,
            'from_name': widget.myProfile?.displayName ?? 'User',
            'chat_key': widget.chatKey,
            'text': text.trim(),
            'created_at_ms': updateId,
          });
          // visual commands
          final raw = text.trim();
          if (raw.startsWith('/')) {
            final cmd = raw.split(RegExp(r'\s+')).first.substring(1).toLowerCase();
            final cmdSnap = await FirebaseDatabase.instance
                .ref('bots/$botId/commands/$cmd')
                .get();
            if (cmdSnap.exists && cmdSnap.value != null) {
              final reply = cmdSnap.value.toString();
              final rid = chatMsgsRef(widget.chatKey).push();
              await rid.set({
                'id': rid.key,
                'sender_id': botId,
                'receiver_id': widget.user.uid,
                'content': reply,
                'type': 'text',
                'created_at': now.toIso8601String(),
                'created_at_ms': now.millisecondsSinceEpoch + 1,
                'from_bot': true,
              });
            }
          }
        } catch (_) {}
      }
      // tables/messages закрыт: собеседник узнаёт о чате из user_chat_index
      // очистить черновик после отправки
      if (effectiveType == 'text') {
        try {
          await FirebaseDatabase.instance
              .ref('drafts/${widget.user.uid}/${widget.chatKey}')
              .remove();
        } catch (_) {}
      }
      if (mounted) setState(() => replyTo = null);
      // Свой индекс + собеседника (если rules позволяют) → чат в списке
      final peerUid = (widget.peer.isSaved || _isGroupOrChannel)
          ? null
          : widget.peer.id;
      try {
        await ChatListSync.ensureIndexed(
          myUid: widget.user.uid,
          chatKey: widget.chatKey,
          peerUid: peerUid,
        );
      } catch (_) {}
      // push outbox для Cloud Function / сервера
      if (!widget.peer.isSaved) {
        final preview = giftDef != null
            ? '🎁 ${giftDef.emoji} ${giftDef.title}'
            : (effectiveType == 'text'
                ? (content.length > 80 ? '${content.substring(0, 80)}…' : content)
                : (effectiveType == 'image'
                    ? '📷 Фото'
                    : effectiveType == 'voice'
                        ? '🎤 Голосовое'
                        : effectiveType == 'circle'
                            ? '⭕ Кружок'
                            : effectiveType == 'video'
                                ? '🎬 Видео'
                                : effectiveType == 'sticker'
                                    ? 'Стикер'
                                    : effectiveType == 'gif'
                                        ? 'GIF'
                                        : effectiveType == 'poll'
                                            ? '📊 Опрос'
                                            : 'Сообщение'));
        final from = widget.myProfile?.displayName ??
            widget.user.email ??
            'SLine';
        // Пуш — побочный эффект: не задерживаем отправку сообщения,
        // если workers.dev/ntfy недоступны.
        unawaited(enqueuePushNotify(
          toUid: widget.peer.id,
          title: from,
          body: preview,
          chatKey: widget.chatKey,
        ));
      }
      return true;
    } catch (e) {
      // Откат: если подарок не попал в инвентарь — вернуть SCoin и удалить
      // уже записанное сообщение (своё сообщение удалять разрешено).
      if (spent && giftDef != null && !inventoryWritten) {
        final key = 'gift_refund_${giftInstance ?? msgRef?.key ?? DateTime.now().millisecondsSinceEpoch}';
        var res = -1;
        for (var i = 0; i < 3 && res == -1; i++) {
          res = await SCoin.claimCredit(widget.user.uid, giftDef.cost, key);
          if (res == -1) {
            await Future.delayed(const Duration(milliseconds: 180));
          }
        }
        if (res != -1) {
          spent = false;
          if (messageWritten && msgRef != null) {
            try {
              await msgRef.remove();
            } catch (_) {}
            messageWritten = false;
          }
        }
      }
      if (mounted) {
        final msg = slErrorText(e);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(msg.isEmpty
                ? 'Не удалось отправить сообщение'
                : msg)));
      }
      return false;
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }


  Future<String?> _uploadFile(File file, String folder) async {
    return await B2Storage.uploadFile(file, folder, widget.user.uid);
  }

  /// Долгий прогресс загрузки: не исчезает через 4 секунды и не
  /// загораживает следующее сообщение об ошибке/успехе.
  void _showUploadSnack(String text) {
    if (!mounted) return;
    _uploadSnack?.close();
    _uploadSnack = ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(hours: 1),
        content: Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }

  void _hideUploadSnack() {
    if (mounted) _uploadSnack?.close();
    _uploadSnack = null;
  }

  void _openMediaViewer(String url, {required bool isVideo}) {
    if (url.trim().isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _MediaViewerPage(url: url, isVideo: isVideo),
    ));
  }

  bool _isAudioFileName(String name, String url) {
    final s = '${name.toLowerCase()} ${url.toLowerCase()}';
    return s.contains('.mp3') ||
        s.contains('.m4a') ||
        s.contains('.aac') ||
        s.contains('.ogg') ||
        s.contains('.opus') ||
        s.contains('.wav') ||
        s.contains('.flac') ||
        s.contains('audio/');
  }

  Future<void> _openOrDownloadFile(String url, String name) async {
    final u = url.trim();
    if (u.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Нет ссылки на файл')));
      }
      return;
    }
    // Аудио, присланное как «файл» — полноценный плеер
    if (_isAudioFileName(name, u)) {
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _AudioFilePlayerSheet(
          url: u,
          title: name.isNotEmpty ? name : 'Аудио',
        ),
      );
      return;
    }
    try {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Скачивание $name…')));
      }
      final ext = name.contains('.')
          ? name.split('.').last
          : (u.contains('.') ? u.split('.').last.split('?').first : 'bin');
      final f = await downloadMediaToTemp(u, extHint: ext);
      Directory dir;
      try {
        dir = await getApplicationDocumentsDirectory();
      } catch (_) {
        dir = await getTemporaryDirectory();
      }
      final safe = name
          .replaceAll(RegExp(r'[^\w\.\-а-яА-ЯёЁ]+'), '_')
          .replaceAll(RegExp(r'_+'), '_');
      final outName = safe.isEmpty
          ? 'file_${DateTime.now().millisecondsSinceEpoch}.$ext'
          : safe;
      final out = File('${dir.path}/$outName');
      if (f.absolute.path != out.absolute.path) {
        await f.copy(out.path);
      }
      if (!mounted) return;
      // Попробовать открыть системным приложением
      var opened = false;
      try {
        final uri = Uri.file(out.path);
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        opened = false;
      }
      if (!opened) {
        try {
          // Android content-less fallback: open original signed URL
          final resolved = B2Storage.isB2Url(u)
              ? await B2Storage.resolveDownloadUrl(u)
              : u;
          if (resolved.startsWith('http')) {
            opened = await launchUrl(Uri.parse(resolved),
                mode: LaunchMode.externalApplication);
          }
        } catch (_) {}
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(opened
              ? 'Открыто: $outName'
              : 'Сохранено: ${out.path}'),
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Файл: ${slErrorText(e)}')));
      }
    }
  }

  Future<void> _playVoice(ChatMessage m) async {
    final raw = (m.fileUrl ?? '').trim();
    if (raw.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Нет файла голосового')));
      }
      return;
    }
    try {
      if (playingId == m.id) {
        await _player.stop();
        if (mounted) setState(() => playingId = null);
        return;
      }
      await _player.stop();
      await _player.setReleaseMode(ReleaseMode.stop);
      await _player.setVolume(1.0);

      try {
        await _player.setAudioContext(AudioContext(
          android: AudioContextAndroid(
            isSpeakerphoneOn: true,
            stayAwake: true,
            contentType: AndroidContentType.music,
            usageType: AndroidUsageType.media,
            audioFocus: AndroidAudioFocus.gain,
          ),
          iOS: AudioContextIOS(
            category: AVAudioSessionCategory.playback,
            options: {AVAudioSessionOptions.defaultToSpeaker},
          ),
        ));
      } catch (_) {}

      if (raw.startsWith('data:')) {
        final comma = raw.indexOf(',');
        if (comma < 0) throw Exception('bad data uri');
        final bytes = base64Decode(raw.substring(comma + 1));
        final dir = await getTemporaryDirectory();
        var ext = 'm4a';
        final head = raw.substring(0, comma).toLowerCase();
        if (head.contains('ogg')) {
          ext = 'ogg';
        } else if (head.contains('mpeg') || head.contains('mp3')) {
          ext = 'mp3';
        } else if (head.contains('wav')) {
          ext = 'wav';
        } else if (head.contains('webm')) {
          ext = 'webm';
        }
        final f = File(
            '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.$ext');
        await f.writeAsBytes(bytes, flush: true);
        await _player.play(DeviceFileSource(f.path));
      } else {
        // 1) скачать локально (с ретраями) 2) UrlSource как запас
        try {
          final f = await downloadMediaToTemp(raw, extHint: 'm4a');
          if (!await f.exists() || await f.length() < 32) {
            throw Exception('пустой файл');
          }
          await _player.play(DeviceFileSource(f.path));
        } catch (_) {
          await _player.play(UrlSource(raw));
        }
      }
      if (mounted) setState(() => playingId = m.id);
      _player.onPlayerComplete.first.then((_) {
        if (mounted && playingId == m.id) {
          setState(() => playingId = null);
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => playingId = null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Голосовое: $e')),
        );
      }
    }
  }

  Future<void> _pickAndSendImage() async {
    try {
      String? path;
      try {
        path = await showModalBottomSheet<String>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) =>
              const InAppGalleryPicker(requestType: RequestType.image),
        );
      } catch (_) {}
      if (path == null || path.isEmpty) {
        final x = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          imageQuality: 85,
        );
        path = x?.path;
      }
      if (path == null || path.isEmpty) return;
      _showUploadSnack('Загрузка фото…');
      final url = await _uploadFile(File(path), 'chat_images');
      _hideUploadSnack();
      if (url != null && url.isNotEmpty) {
        await _send(type: 'image', fileUrl: url);
      } else {
        throw Exception('Не удалось загрузить');
      }
    } catch (e) {
      _hideUploadSnack();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Фото: ${slErrorText(e)}')));
      }
    }
  }

  Future<void> _pickAndSendVideo() async {
    try {
      final path = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => const InAppGalleryPicker(requestType: RequestType.video),
      );
      if (path == null || path.isEmpty) return;
      _showUploadSnack('Загрузка видео…');
      final url = await _uploadFile(File(path), 'chat_videos');
      _hideUploadSnack();
      if (url != null) await _send(type: 'video', fileUrl: url);
    } catch (e) {
      _hideUploadSnack();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Видео: ${slErrorText(e)}')));
      }
    }
  }

  Future<void> _pickAndSendFile() async {
    try {
      final x = await openFile();
      if (x == null) return;
      final path = x.path;
      if (path.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Не удалось открыть файл')));
        }
        return;
      }
      if (mounted) {
        _showUploadSnack('Загрузка ${x.name}…');
      }
      final url = await _uploadFile(File(path), 'chat_files');
      _hideUploadSnack();
      if (url != null) {
        await _send(
          type: 'file',
          content: x.name,
          fileUrl: url,
        );
      }
    } catch (e) {
      _hideUploadSnack();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Файл: ${slErrorText(e)}')));
      }
    }
  }

  Future<void> _startCircleInChat() async {
    // Новая сессия — всё, что стартовало раньше, считается отменённым
    final session = ++_circleSession;
    _recTick?.cancel();

    if (mounted) {
      setState(() {
        recording = true;
        recordingLocked = false;
        recordingCancelZone = false;
        _recDrag = Offset.zero;
        _recStartedAt = DateTime.now();
        _recSeconds = 0;
        _circleCamReady = false;
      });
    }
    // Таймер сразу (даже пока камера поднимается)
    _recTick = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted || !recording || session != _circleSession) return;
      final s = DateTime.now().difference(_recStartedAt!).inMilliseconds;
      setState(() => _recSeconds = s);
    });

    CameraController? ctrl;
    try {
      final cam = await Permission.camera.request();
      final mic = await Permission.microphone.request();
      if (session != _circleSession) return;
      if (!cam.isGranted || !mic.isGranted) {
        if (mounted && session == _circleSession) {
          setState(() => recording = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Нужен доступ к камере и микрофону')));
        }
        return;
      }

      final cams = await availableCameras();
      if (session != _circleSession) return;
      if (cams.isEmpty) throw Exception('Камера не найдена');

      final front = cams.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.front);
      final desc = cams[front >= 0 ? front : 0];

      // Старый контроллер убираем только через сессию
      final old = _circleCam;
      _circleCam = null;
      if (mounted) setState(() => _circleCamReady = false);
      if (old != null) {
        try {
          if (old.value.isRecordingVideo) await old.stopVideoRecording();
        } catch (_) {}
        try {
          await old.dispose();
        } catch (_) {}
      }
      if (session != _circleSession) return;

      ctrl = CameraController(
        desc,
        ResolutionPreset.medium,
        enableAudio: true,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await ctrl.initialize();
      if (session != _circleSession || !mounted) {
        try {
          await ctrl.dispose();
        } catch (_) {}
        return;
      }

      // Превью сразу, запись — следом
      _circleCam = ctrl;
      if (mounted) setState(() => _circleCamReady = true);

      await ctrl.startVideoRecording();
      if (session != _circleSession || !mounted || !recording) {
        // Сессию отменили во время старта — аккуратно гасим ТОЛЬКО этот ctrl
        try {
          if (ctrl.value.isRecordingVideo) await ctrl.stopVideoRecording();
        } catch (_) {}
        if (identical(_circleCam, ctrl)) {
          _circleCam = null;
          if (mounted) setState(() => _circleCamReady = false);
        }
        try {
          await ctrl.dispose();
        } catch (_) {}
        return;
      }

      HapticFeedback.mediumImpact();
    } catch (e) {
      if (session != _circleSession) return;
      try {
        await ctrl?.dispose();
      } catch (_) {}
      if (identical(_circleCam, ctrl)) {
        _circleCam = null;
      }
      if (mounted) {
        setState(() {
          recording = false;
          recordingLocked = false;
          _circleCamReady = false;
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Кружок: ${slErrorText(e)}')));
      }
    }
  }

  Future<void> _disposeCircleCam() async {
    final c = _circleCam;
    _circleCam = null;
    if (mounted) {
      setState(() => _circleCamReady = false);
    } else {
      _circleCamReady = false;
    }
    // Дать кадру убрать CameraPreview до dispose
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      if (c != null && c.value.isInitialized) {
        if (c.value.isRecordingVideo) {
          try {
            await c.stopVideoRecording();
          } catch (_) {}
        }
        await c.dispose();
      }
    } catch (_) {}
  }

  Future<void> _finishCircleInChat({required bool send}) async {
    if (!circleMode) return;
    // Инвалидируем незавершённый start
    _circleSession++;
    final c = _circleCam;
    final elapsed = _recSeconds;
    _recTick?.cancel();
    _recTick = null;

    // Сначала убираем превью из дерева
    if (mounted) {
      setState(() {
        recording = false;
        recordingLocked = false;
        recordingCancelZone = false;
        _recDrag = Offset.zero;
        _recSeconds = 0;
        _circleCamReady = false;
        _circleCam = null; // CameraPreview больше не ссылается
      });
    } else {
      _circleCam = null;
      _circleCamReady = false;
      recording = false;
    }

    await Future<void>.delayed(const Duration(milliseconds: 50));

    XFile? file;
    try {
      if (c != null && c.value.isInitialized) {
        try {
          if (c.value.isRecordingVideo) {
            file = await c.stopVideoRecording();
          }
        } catch (_) {}
        try {
          await c.dispose();
        } catch (_) {}
      }
    } catch (_) {}

    if (!send || file == null) {
      try {
        if (file != null) await File(file.path).delete();
      } catch (_) {}
      return;
    }
    if (elapsed < 500) {
      try {
        await File(file.path).delete();
      } catch (_) {}
      return;
    }

    try {
      var localPath = file.path;
      final dir = await getTemporaryDirectory();
      final stable = File(
          '${dir.path}/circle_local_${DateTime.now().millisecondsSinceEpoch}.mp4');
      try {
        await File(file.path).copy(stable.path);
        localPath = stable.path;
      } catch (_) {}
      final localId = 'local_${DateTime.now().millisecondsSinceEpoch}';
      final localMsg = ChatMessage(
        id: localId,
        senderId: widget.user.uid,
        receiverId: widget.peer.isSaved ? widget.user.uid : widget.peer.id,
        content: '',
        type: 'circle',
        fileUrl: localPath,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );
      if (mounted) setState(() => pendingLocal.add(localMsg));
      _showUploadSnack('Отправка кружка…');
      final url = await _uploadFile(File(localPath), 'chat_circles');
      _hideUploadSnack();
      if (url == null || url.isEmpty) throw Exception('Не удалось загрузить');
      await _send(type: 'circle', fileUrl: url, content: '');
      if (mounted) {
        setState(() => pendingLocal.removeWhere((m) => m.id == localId));
      }
    } catch (e) {
      _hideUploadSnack();
      if (mounted) {
        setState(() {
          pendingLocal.removeWhere((m) => m.id.startsWith('local_'));
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Кружок: ${slErrorText(e)}'),
            duration: const Duration(seconds: 5),
          ),
        );
      }
    }
  }

  Future<void> _finishAnyRecord({required bool send}) async {
    if (circleMode) {
      await _finishCircleInChat(send: send);
    } else {
      await _finishVoiceRecord(send: send);
    }
  }

  Future<void> _startVoiceRecord() async {
    try {
      final mic = await Permission.microphone.request();
      if (!mic.isGranted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Нужен доступ к микрофону')));
        }
        return;
      }
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
          const RecordConfig(encoder: AudioEncoder.aacLc), path: path);
      if (mounted) {
        _recTick?.cancel();
        _recStartedAt = DateTime.now();
        _recSeconds = 0;
        _recTick = Timer.periodic(const Duration(milliseconds: 100), (_) {
          if (!mounted || !recording) return;
          final s = DateTime.now().difference(_recStartedAt!).inMilliseconds;
          setState(() => _recSeconds = s);
        });
        setState(() {
          recording = true;
          recordingLocked = false;
          recordingCancelZone = false;
          _recDrag = Offset.zero;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => recording = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Голос: ${slErrorText(e)}')));
      }
    }
  }

  Future<void> _finishVoiceRecord({required bool send}) async {
    if (!recording) return;
    try {
      final path = await _recorder.stop();
      _recTick?.cancel();
      _recTick = null;
      setState(() {
        recording = false;
        recordingLocked = false;
        recordingCancelZone = false;
        _recDrag = Offset.zero;
        _recSeconds = 0;
      });
      if (!send || path == null) {
        if (path != null) {
          try {
            await File(path).delete();
          } catch (_) {}
        }
        return;
      }
      final src = File(path);
      if (!await src.exists() || await src.length() < 64) {
        throw Exception('Пустая запись');
      }
      // Стабильный .m4a путь
      final dir = await getTemporaryDirectory();
      final stable = File(
          '${dir.path}/voice_send_${DateTime.now().millisecondsSinceEpoch}.m4a');
      await src.copy(stable.path);
      _showUploadSnack('Отправка голосового…');
      final url = await _uploadFile(stable, 'chat_voice');
      _hideUploadSnack();
      if (url == null || url.isEmpty) {
        throw Exception('Не удалось загрузить голосовое');
      }
      await _send(type: 'voice', fileUrl: url);
    } catch (e) {
      _hideUploadSnack();
      if (mounted) {
        setState(() {
          recording = false;
          recordingLocked = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Голос: ${slErrorText(e)}'),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    }
  }

  Future<void> _toggleVoice() async {
    if (recording) {
      await _finishVoiceRecord(send: true);
    } else {
      await _startVoiceRecord();
    }
  }

  Future<void> _resolveEntity() async {
    final k = widget.chatKey;
    final pid = widget.peer.id;
    final looksEntity = k.startsWith('g_') ||
        k.startsWith('c_') ||
        pid.startsWith('g_') ||
        pid.startsWith('c_');
    if (!looksEntity) return;
    final info = await slResolveEntity(k, entityIdHint: pid);
    if (!mounted || info == null) return;
    setState(() => _entityInfo = info);
    _ensureSenderProfiles(messages);
  }

  bool get _isGroupChat {
    if (_entityInfo != null) return !_entityInfo!.isChannel;
    if (widget.chatKey.startsWith('c_')) return false;
    return widget.chatKey.startsWith('g_');
  }

  void _ensureSenderProfiles(List<ChatMessage> msgs) {
    if (!_isGroupChat) return;
    final me = widget.user.uid;
    final ids = <String>[];
    for (final m in msgs) {
      final sid = m.senderId;
      if (sid.isEmpty || sid == me || sid == kSLineSystemUid) continue;
      if (m.fromSline || m.type == 'gift' || m.type == 'scoin_transfer') continue;
      if (_senderProfiles.containsKey(sid) || _senderLoading.contains(sid)) {
        continue;
      }
      if (!ids.contains(sid)) ids.add(sid);
      if (ids.length >= 40) break;
    }
    for (final id in ids) {
      _senderLoading.add(id);
      loadProfile(id).then((p) {
        if (!mounted) return;
        setState(() {
          _senderLoading.remove(id);
          _senderProfiles[id] = p ??
              Profile(
                id: id,
                firstName: 'Участник',
                username: id.length > 6 ? id.substring(0, 6) : id,
              );
        });
      }).catchError((_) {
        if (mounted) setState(() => _senderLoading.remove(id));
      });
    }
  }

  bool get _isGroupOrChannel =>
      _entityInfo != null ||
      widget.chatKey.startsWith('g_') ||
      widget.chatKey.startsWith('c_');

  Future<void> _openGroupOrChannelInfo() async {
    final info = _entityInfo ??
        await slResolveEntity(widget.chatKey, entityIdHint: widget.peer.id);
    final isChannel =
        info?.isChannel ?? widget.chatKey.startsWith('c_');
    final id = info?.id ??
        ((widget.chatKey.startsWith('c_') || widget.chatKey.startsWith('g_'))
            ? widget.chatKey.substring(2)
            : widget.peer.id);
    final uid = widget.user.uid;
    final isAdmin = info != null &&
        ((info.adminId.isNotEmpty && info.adminId == uid) ||
            (info.ownerId.isNotEmpty && info.ownerId == uid));
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => GroupChannelInfoPage(
        user: widget.user,
        chatKey: widget.chatKey,
        entityId: id,
        name: info?.name ?? widget.peer.displayName,
        avatarUrl: info?.avatarUrl ?? widget.peer.avatarUrl,
        description: info?.description ?? '',
        isPublic: info?.isPublic ?? true,
        slug: info?.slug.isNotEmpty == true ? info!.slug : widget.peer.username,
        isAdmin: isAdmin,
        isChannel: isChannel,
      ),
    ));
  }

  Future<void> _checkContact() async {
    // Группы и каналы — не контакты, баннер не показываем
    if (widget.peer.isSaved || _isGroupOrChannel) {
      isContact = true;
      return;
    }
    try {
      final snap = await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}/${widget.peer.id}')
          .get();
      if (mounted) setState(() => isContact = snap.exists);
    } catch (_) {
      if (mounted) setState(() => isContact = false);
    }
  }

  Future<void> _addContact() async {
    try {
      await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}/${widget.peer.id}')
          .set(true);
      if (mounted) {
        setState(() {
          isContact = true;
          contactBannerDismissed = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Добавлен в контакты')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
      }
    }
  }

  Future<void> _removeContact(String uid) async {
    try {
      await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}/$uid')
          .remove();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Удалён из контактов')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
      }
    }
  }

  void _replyAndFocus(ChatMessage m) {
    setState(() => replyTo = m);
    Future.microtask(() => _msgFocus.requestFocus());
  }

  Future<void> _jumpToMessage(String? id) async {
    if (id == null || id.isEmpty) return;
    final all = [...messages, ...pendingLocal];
    final idx = all.indexWhere((m) => m.id == id);
    if (idx < 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Сообщение не найдено в чате')),
        );
      }
      return;
    }
    setState(() => _highlightMsgId = id);
    // ListView не reverse — индекс сверху вниз
    await Future.delayed(const Duration(milliseconds: 30));
    final key = _msgKeys[id];
    if (key?.currentContext != null) {
      await Scrollable.ensureVisible(
        key!.currentContext!,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
        alignment: 0.35,
      );
    } else if (scrollCtrl.hasClients) {
      final max = scrollCtrl.position.maxScrollExtent;
      final est = (idx / all.length.clamp(1, 9999)) * max;
      await scrollCtrl.animateTo(
        est.clamp(0.0, max),
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );
    }
    await Future.delayed(const Duration(milliseconds: 1600));
    if (mounted && _highlightMsgId == id) {
      setState(() => _highlightMsgId = null);
    }
  }

  @override
  void dispose() {
    _uploadSnack?.close();
    sub?.cancel();
    typingSub?.cancel();
    _typingDebounce?.cancel();
    _typingClear?.cancel();
    _recTick?.cancel();
    msgCtrl.removeListener(_onComposeChanged);
    _draftDebounce?.cancel();
    // финальный сейв черновика при выходе
    final draftText = msgCtrl.text;
    _saveDraft(draftText);
    msgCtrl.dispose();
    _msgFocus.dispose();
    scrollCtrl.dispose();
    _recorder.dispose();
    _player.dispose();
    _micHoldTimer?.cancel();
    _removeMicGlobalRoute();
    _circleSession++;
    final c = _circleCam;
    _circleCam = null;
    try {
      c?.dispose();
    } catch (_) {}
    try {
      FirebaseDatabase.instance
          .ref('typing/${widget.chatKey}/${widget.user.uid}')
          .remove();
    } catch (_) {}
    super.dispose();
  }


  @override
  Widget build(BuildContext context) {
    final peer = widget.peer;
    final entity = _entityInfo;
    final entityName = entity?.name.trim() ?? '';
    final entityAvatar = entity?.avatarUrl?.trim() ?? '';
    final entitySlug = entity?.slug.trim() ?? '';
    final isChannelChat =
        entity?.isChannel ?? widget.chatKey.startsWith('c_');
    final headerName = entityName.isNotEmpty ? entityName : peer.displayName;
    final headerAvatar =
        entityAvatar.isNotEmpty ? entityAvatar : peer.avatarUrl;
    final headerSlug = entitySlug.isNotEmpty ? entitySlug : peer.username;
    final statusText = peerTyping
        ? 'печатает…'
        : peer.isSaved
            ? 'заметки'
            : _isGroupOrChannel
                ? (isChannelChat
                    ? (headerSlug.isNotEmpty && headerSlug != 'channel'
                        ? '@$headerSlug'
                        : 'канал')
                    : (headerSlug.isNotEmpty && headerSlug != 'group'
                        ? '@$headerSlug'
                        : 'группа'))
                : (headerSlug.isNotEmpty
                    ? '@$headerSlug'
                    : 'был(а) недавно');

    final screenW = MediaQuery.of(context).size.width;
    final embedded = widget.embedded;
    final wall = themeCtrl.chatWallpaper ??
        (themeCtrl.light
            ? const Color(0xFFC8E6C9)
            : const Color(0xFF1A1F18));
    // Весь чат едет за пальцем вправо → назад к списку.
    // Material с цветом обоев — без чёрного экрана под свайпом.
    // В планшетной правой панели свайп-закрытие отключён.
    return GestureDetector(
      onHorizontalDragUpdate: embedded
          ? null
          : (d) {
              if (d.delta.dx <= 0 && _pageDx <= 0) return;
              setState(() {
                _pageDx = (_pageDx + d.delta.dx).clamp(0.0, screenW);
              });
            },
      onHorizontalDragEnd: embedded
          ? null
          : (d) {
              final v = d.primaryVelocity ?? 0;
              if (_pageDx > screenW * 0.28 || v > 700) {
                Navigator.of(context).maybePop();
              } else {
                setState(() => _pageDx = 0);
              }
            },
      child: Transform.translate(
        offset: Offset(embedded ? 0 : _pageDx, 0),
        child: Material(
          elevation: !embedded && _pageDx > 0 ? 12 : 0,
          shadowColor: Colors.black54,
          color: wall,
          child: Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: true,
      // Обои и сообщения заходят под шапку — без серой «рамки»
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight + 0.7),
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: AppBar(
              elevation: 0,
              scrolledUnderElevation: 0,
              backgroundColor: (themeCtrl.light
                      ? Colors.white
                      : const Color(0xFF17212B))
                  .withValues(alpha: themeCtrl.light ? 0.88 : 0.92),
              surfaceTintColor: Colors.transparent,
              shadowColor: Colors.transparent,
              automaticallyImplyLeading: false,
              titleSpacing: 0,
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(0.7),
                child: Container(height: 0.7, color: themeCtrl.line),
              ),
              title: Row(children: [
                if (!widget.embedded || _selecting)
                  IconButton(
                    icon: Icon(
                        _selecting
                            ? Icons.close_rounded
                            : Icons.arrow_back_ios_new_rounded,
                        size: 22,
                        color: SLineColors.accentA),
                    onPressed: () {
                      if (_selecting) {
                        _exitMsgSelection();
                      } else {
                        Navigator.of(context).maybePop();
                      }
                    },
                  )
                else
                  const SizedBox(width: 8),
                if (_selecting)
                  Expanded(
                    child: Text(
                      'Выбрано: ${_selectedMsgIds.length}',
                      style: TextStyle(
                        color: themeCtrl.text,
                        fontWeight: FontWeight.w700,
                        fontSize: 17,
                      ),
                    ),
                  )
                else ...[
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: peer.isSaved
                          ? () => _openSavedTabs()
                          : _isGroupOrChannel
                              ? () => _openGroupOrChannelInfo()
                              : () {
                                  Navigator.of(context).push(MaterialPageRoute(
                                      builder: (_) => ProfilePage(
                                          user: widget.user,
                                          profile: peer,
                                          isMe: false)));
                                },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text.rich(
                            TextSpan(
                              text: peer.isSaved ? 'Избранное' : headerName,
                              children: [
                                if (peer.isVerified)
                                  WidgetSpan(
                                    alignment: PlaceholderAlignment.middle,
                                    child: Padding(
                                      padding: const EdgeInsets.only(left: 4),
                                      child: Icon(Icons.verified_rounded,
                                          color: SLineColors.accentA, size: 16),
                                    ),
                                  ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                              color: themeCtrl.text,
                            ),
                          ),
                          Text(
                            statusText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontStyle: peerTyping
                                  ? FontStyle.italic
                                  : FontStyle.normal,
                              color: peerTyping
                                  ? SLineColors.accentA
                                  : themeCtrl.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (peer.isSaved)
                    const Padding(
                      padding: EdgeInsets.only(right: 12),
                      child: Icon(Icons.bookmark_rounded,
                          color: Color(0xFFF5A623), size: 22),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onTap: () {
                          if (_isGroupOrChannel) {
                            _openGroupOrChannelInfo();
                            return;
                          }
                          Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => ProfilePage(
                                  user: widget.user,
                                  profile: peer,
                                  isMe: false)));
                        },
                        child: _Avatar(
                          name: headerName,
                          color: peer.colorValue,
                          url: headerAvatar,
                          size: 38,
                        ),
                      ),
                    ),
                ],
              ]),
            ),
          ),
        ),
      ),
      // Обои на весь экран (в т.ч. под полем ввода) — как в Telegram
      body: Stack(children: [
        Positioned.fill(
          child: Image.asset(
            themeCtrl.light
                ? 'assets/wallpapers/chat_doodle.jpg'
                : 'assets/wallpapers/chat_doodle_dark.jpg',
            fit: BoxFit.cover,
            alignment: Alignment.center,
            errorBuilder: (_, __, ___) => CustomPaint(
              painter: _ChatDoodlePainter(
                base: themeCtrl.chatWallpaper ??
                    (themeCtrl.light
                        ? const Color(0xFFC8E6C9)
                        : const Color(0xFF0A0E12)),
                light: themeCtrl.light,
              ),
            ),
          ),
        ),
        // Лёгкое затемнение в тёмной теме, чтобы пузыри читались
        if (!themeCtrl.light)
          Positioned.fill(
            child: Container(color: Colors.black.withValues(alpha: 0.35)),
          ),
        Column(children: [
        if (!widget.peer.isSaved &&
            !_isGroupOrChannel &&
            !isContact &&
            !contactBannerDismissed)
          // Баннер только для личных чатов (не группы/каналы)
          Padding(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top + kToolbarHeight,
            ),
            child: Material(
              elevation: 2,
              color: themeCtrl.light
                  ? const Color(0xFFE3F2FD)
                  : const Color(0xFF1B2A40),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Добавить ${widget.peer.displayName} в контакты?',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: themeCtrl.text,
                        ),
                      ),
                    ),
                    TextButton(
                        onPressed: () =>
                            setState(() => contactBannerDismissed = true),
                        child: const Text('Отмена')),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: _addContact,
                      style: FilledButton.styleFrom(
                        backgroundColor: SLineColors.accentA,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Добавить'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          child: Stack(
            children: [
            Positioned.fill(
              child: (!msgsReady)
                ? const Center(
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : (messages.isEmpty && pendingLocal.isEmpty)
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.chat_bubble_outline,
                            size: 48, color: themeCtrl.muted),
                        const SizedBox(height: 12),
                        Text('Нет сообщений',
                            style: TextStyle(
                                fontSize: 16, color: themeCtrl.muted)),
                        const SizedBox(height: 8),
                        Text('Отправьте стикер, чтобы начать',
                            style: TextStyle(
                                fontSize: 13, color: themeCtrl.muted)),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _showStickers,
                          icon: const Icon(Icons.emoji_emotions_outlined),
                          label: const Text('Стикер'),
                          style: FilledButton.styleFrom(
                              backgroundColor: SLineColors.accentA),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
            controller: scrollCtrl,
            // низ: место под прозрачную панель (сообщения видны «сквозь» неё)
            padding: EdgeInsets.fromLTRB(
                12,
                8 + MediaQuery.of(context).padding.top + kToolbarHeight,
                12,
                88 + MediaQuery.of(context).padding.bottom),
            itemCount: messages.length + pendingLocal.length,
            itemBuilder: (_, i) {
              final all = [...messages, ...pendingLocal];
              final m = all[i];
              final me = m.senderId == widget.user.uid && !m.fromSline;
              final isPending = m.id.startsWith('local_');
              final gKey = _msgKeys.putIfAbsent(m.id, () => GlobalKey());
              final highlighted = _highlightMsgId == m.id;
              final showSender = _isGroupChat &&
                  !me &&
                  !m.fromSline &&
                  m.type != 'gift' &&
                  m.senderId.isNotEmpty;
              final senderProfile =
                  showSender ? _senderProfiles[m.senderId] : null;
              final senderName = senderProfile?.displayName ?? 'Участник';
              return TweenAnimationBuilder<double>(
                key: ValueKey(m.id),
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                builder: (ctx, t, child) => Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(me ? 16 * (1 - t) : -16 * (1 - t), 8 * (1 - t)),
                    child: child,
                  ),
                ),
                child: Container(
                key: gKey,
                decoration: highlighted
                    ? BoxDecoration(
                        color: SLineColors.accentA.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(16),
                      )
                    : null,
                child: _SwipeReply(
                onReply: () => _replyAndFocus(m),
                onSwipeBack: () => Navigator.of(context).maybePop(),
                child: Align(
                  alignment: m.type == 'gift'
                      ? Alignment.center
                      : (me ? Alignment.centerRight : Alignment.centerLeft),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (showSender)
                        Padding(
                          padding:
                              const EdgeInsets.only(right: 6, bottom: 10),
                          child: _Avatar(
                            name: senderName,
                            color: senderProfile?.colorValue ??
                                SLineColors.accentB,
                            url: senderProfile?.avatarUrl,
                            size: 28,
                          ),
                        ),
                      Flexible(
                        child: GestureDetector(
                    onTap: () {
                      if (_selecting) {
                        setState(() {
                          if (_selectedMsgIds.contains(m.id)) {
                            _selectedMsgIds.remove(m.id);
                            if (_selectedMsgIds.isEmpty) _selecting = false;
                          } else {
                            _selectedMsgIds.add(m.id);
                          }
                        });
                      } else {
                        _msgMenu(m, me);
                      }
                    },
                    onLongPress: () {
                      if (recording) return;
                      HapticFeedback.mediumImpact();
                      FocusManager.instance.primaryFocus?.unfocus();
                      setState(() {
                        _selecting = true;
                        _selectedMsgIds.add(m.id);
                      });
                    },
                    onDoubleTap: () {
                      if (!_selecting) _toggleReaction(m, '❤️');
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      constraints: BoxConstraints(
                          maxWidth: m.type == 'gift'
                              ? MediaQuery.of(context).size.width * 0.7
                              : MediaQuery.of(context).size.width *
                                  (showSender ? 0.72 : 0.78)),
                      // Медиа / подарки / emoji-games без пузырька (как в Telegram)
                      padding: (m.type == 'circle' ||
                              m.type == 'image' ||
                              m.type == 'video' ||
                              m.type == 'gif' ||
                              m.type == 'sticker' ||
                              m.type == 'gift' ||
                              TgEmojiGame.detect(
                                      sanitizeChatText(m.content).trim()) !=
                                  null)
                          ? EdgeInsets.zero
                          : const EdgeInsets.fromLTRB(14, 10, 14, 8),
                      decoration: () {
                        final noBubble = m.type == 'circle' ||
                            m.type == 'image' ||
                            m.type == 'video' ||
                            m.type == 'gif' ||
                            m.type == 'sticker' ||
                            m.type == 'gift' ||
                            TgEmojiGame.detect(
                                    sanitizeChatText(m.content).trim()) !=
                                null;
                        if (_selectedMsgIds.contains(m.id)) {
                          return BoxDecoration(
                            color: SLineColors.accentA.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(12),
                          );
                        }
                        if (noBubble) {
                          return const BoxDecoration(color: Colors.transparent);
                        }
                        return BoxDecoration(
                          gradient: me
                              ? LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    themeCtrl.bubbleMeA,
                                    themeCtrl.bubbleMeB,
                                  ],
                                )
                              : null,
                          color: me ? null : themeCtrl.bubbleThem,
                          borderRadius: BorderRadius.only(
                            topLeft: const Radius.circular(16),
                            topRight: const Radius.circular(16),
                            bottomLeft: Radius.circular(me ? 16 : 4),
                            bottomRight: Radius.circular(me ? 4 : 16),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                  alpha: themeCtrl.light ? 0.08 : 0.28),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                          border: me
                              ? null
                              : Border.all(
                                  color: themeCtrl.light
                                      ? Colors.black.withValues(alpha: 0.04)
                                      : Colors.white.withValues(alpha: 0.05),
                                ),
                        );
                      }(),
                      child: IgnorePointer(
                        ignoring: _selecting,
                        child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (showSender)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Text(
                                senderName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: SLineColors.accentA,
                                ),
                              ),
                            ),
                          if ((m.replyPreview != null ||
                                  m.replyToId != null) &&
                              m.type != 'circle') ...[
                            GestureDetector(
                              onTap: () => _jumpToMessage(m.replyToId),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(6),
                                margin: const EdgeInsets.only(bottom: 6),
                                decoration: BoxDecoration(
                                  border: Border(
                                      left: BorderSide(
                                          color: me
                                              ? Colors.white70
                                              : SLineColors.accentA,
                                          width: 3)),
                                  color: Colors.black12,
                                ),
                                child: Text(m.replyPreview ?? 'Сообщение',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: me
                                            ? Colors.white70
                                            : themeCtrl.muted)),
                              ),
                            ),
                          ],
                          _body(m, me),
                          if (isPending)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Icon(Icons.schedule,
                                  size: 14,
                                  color: themeCtrl.muted),
                            ),
                          if (m.reactions.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  for (final e in m.reactions.entries)
                                    if (e.value.isNotEmpty)
                                      GestureDetector(
                                        onTap: () =>
                                            _toggleReaction(m, e.key),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: e.value.contains(
                                                    widget.user.uid)
                                                ? SLineColors.mint
                                                    .withValues(alpha: 0.25)
                                                : (me
                                                    ? Colors.white24
                                                    : themeCtrl.panel),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color: e.value.contains(
                                                      widget.user.uid)
                                                  ? SLineColors.mint
                                                  : themeCtrl.line,
                                            ),
                                          ),
                                          child: Text(
                                              '${e.key} ${e.value.length}',
                                              style: TextStyle(
                                                  fontSize: 12,
                                                  color: me
                                                      ? Colors.white
                                                      : themeCtrl.text)),
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          // Время: для медиа — тёмный бейдж (как в TG), иначе под текстом
                          if (m.timeLabel.isNotEmpty &&
                              m.type != 'image' &&
                              m.type != 'video' &&
                              m.type != 'gif' &&
                              m.type != 'sticker' &&
                              m.type != 'circle' &&
                              m.type != 'gift')
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Align(
                                alignment: Alignment.bottomRight,
                                child: Text(m.timeLabel,
                                    style: TextStyle(
                                        fontSize: 10,
                                        color: me
                                            ? Colors.white70
                                            : themeCtrl.muted)),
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
                ),
              ),
              );
            },
          ),
            ),
            if (showScrollDown)
              Positioned(
                right: 14,
                bottom: 90 + MediaQuery.of(context).padding.bottom,
                child: Material(
                  color: themeCtrl.light
                      ? Colors.white.withValues(alpha: 0.72)
                      : const Color(0xFF2A2F38).withValues(alpha: 0.85),
                  shape: const CircleBorder(),
                  elevation: 2,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      if (scrollCtrl.hasClients) {
                        scrollCtrl.animateTo(
                          scrollCtrl.position.maxScrollExtent,
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                        );
                      }
                    },
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(Icons.arrow_downward_rounded, size: 22),
                    ),
                  ),
                ),
              ),
            // Оверлей кружка прямо в чате (как в TG)
            if (recording && circleMode && _circleCam != null && _circleCamReady)
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.55),
                    alignment: Alignment.center,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 220,
                          height: 220,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              CustomPaint(
                                size: const Size(220, 220),
                                painter: _CircleProgressPainter(
                                  progress:
                                      (_recSeconds / 60000).clamp(0.0, 1.0),
                                  color: recordingCancelZone
                                      ? const Color(0xFFFF3B30)
                                      : const Color(0xFF3390EC),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(8),
                                child: ClipOval(
                                  child: SizedBox(
                                    width: 200,
                                    height: 200,
                                    child: FittedBox(
                                      fit: BoxFit.cover,
                                      child: SizedBox(
                                        width: _circleCam!.value.previewSize
                                                ?.height ??
                                            200,
                                        height: _circleCam!.value.previewSize
                                                ?.width ??
                                            200,
                                        child: CameraPreview(_circleCam!),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          recordingCancelZone
                              ? 'Отпустите — отмена'
                              : recordingLocked
                                  ? 'Запись закреплена'
                                  : '← отмена  ·  ↑ закрепить',
                          style: TextStyle(
                            color: recordingCancelZone
                                ? const Color(0xFFFF3B30)
                                : Colors.white.withValues(alpha: 0.9),
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              // В режиме выделения панель ввода заменяется панелью действий —
              // панели не перекрывают друг друга.
              child: _selecting
                  ? _buildSelectionBar()
                  : (_isBotChat && !_botStarted)
                      ? _buildBotStartBar()
                      : _buildComposerBar(),
            ),
          ], // Expanded Stack children
        ), // Expanded Stack
      ), // Expanded
        ], // Column children
      ), // Column
      ], // body Stack children
    ), // body Stack
      ), // Scaffold
    ), // Material
      ), // Transform.translate
    ); // GestureDetector
  }


  Future<void> _initBotChat() async {
    final p = widget.peer;
    final isBot = p.isBot ||
        p.username.toLowerCase().endsWith('bot') ||
        widget.chatKey.contains('bot');
    if (!isBot) {
      if (mounted) setState(() {
        _isBotChat = false;
        _botStarted = true;
      });
      return;
    }
    // double-check bots table
    try {
      final snap =
          await FirebaseDatabase.instance.ref('bots/${p.id}').get();
      if (!snap.exists) {
        // username ends with bot but not a real bot record
        if (mounted) setState(() {
          _isBotChat = p.isBot;
          _botStarted = !p.isBot;
        });
        if (!p.isBot) return;
      } else {
        if (mounted) setState(() => _isBotChat = true);
      }
    } catch (_) {
      if (mounted) setState(() => _isBotChat = p.isBot);
    }
    if (!_isBotChat && !p.isBot) return;
    if (mounted) setState(() => _isBotChat = true);
    try {
      final st = await FirebaseDatabase.instance
          .ref('bot_users/${p.id}/${widget.user.uid}')
          .get();
      final started = st.exists &&
          (st.value is Map
              ? (st.value as Map)['started'] == true
              : st.value == true);
      if (mounted) setState(() => _botStarted = started);
    } catch (_) {
      if (mounted) setState(() => _botStarted = false);
    }
  }

  Future<void> _startBot() async {
    if (_botStartLoading) return;
    setState(() => _botStartLoading = true);
    try {
      final botId = widget.peer.id;
      final now = DateTime.now().toUtc().toIso8601String();
      await FirebaseDatabase.instance
          .ref('bot_users/$botId/${widget.user.uid}')
          .set({'started': true, 'at': now});
      // index chat
      final key = widget.chatKey;
      await FirebaseDatabase.instance
          .ref('user_chat_index/${widget.user.uid}/$key')
          .update({
        'peer_id': botId,
        'type': 'bot',
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      });
      // auto /start reply from visual commands
      try {
        final cmdSnap = await FirebaseDatabase.instance
            .ref('bots/$botId/commands/start')
            .get();
        final text = cmdSnap.exists
            ? cmdSnap.value.toString()
            : 'Бот запущен. Напишите сообщение.';
        final msgId = 'bot${DateTime.now().millisecondsSinceEpoch}';
        await chatMsgsRef(key).child(msgId).set({
          'sender_id': botId,
          'receiver_id': widget.user.uid,
          'type': 'text',
          'text': text,
          'created_at': now,
          'created_at_ms': DateTime.now().millisecondsSinceEpoch,
          'from_bot': true,
        });
      } catch (_) {}
      if (mounted) setState(() => _botStarted = true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Не удалось: $e')));
      }
    } finally {
      if (mounted) setState(() => _botStartLoading = false);
    }
  }

  Widget _buildBotStartBar() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton(
            onPressed: _botStartLoading ? null : _startBot,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF2AABEE),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: _botStartLoading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('START',
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                        fontSize: 16)),
          ),
        ),
      ),
    );
  }

  Widget _buildComposerBar() {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Container(
      decoration: BoxDecoration(
        color: (themeCtrl.light ? Colors.white : const Color(0xFF17212B))
            .withValues(alpha: themeCtrl.light ? 0.94 : 0.96),
        border: Border(top: BorderSide(color: themeCtrl.line, width: 0.7)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (replyTo != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
                decoration: BoxDecoration(
                  color: themeCtrl.input,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(children: [
                  Container(
                    width: 3,
                    height: 30,
                    decoration: BoxDecoration(
                      color: SLineColors.accentA,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.reply_rounded,
                      size: 16, color: SLineColors.accentA),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      replyTo!.content.isEmpty
                          ? replyTo!.type
                          : replyTo!.content,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: themeCtrl.text, fontSize: 14),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.close_rounded,
                        size: 18, color: themeCtrl.muted),
                    onPressed: () => setState(() => replyTo = null),
                  ),
                ]),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(8, 6, 8, 6 + bottom),
            // Кнопка микрофона не размонтируется при старте записи —
            // иначе long-press обрывается и нельзя сразу тянуть вверх/влево
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (!recording) ...[
                  SizedBox(
                    width: 42,
                    height: 42,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.attach_file_rounded,
                          size: 24, color: themeCtrl.muted),
                      onPressed: _showAttachSheet,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 42),
                      decoration: BoxDecoration(
                        color: themeCtrl.input,
                        borderRadius: BorderRadius.circular(21),
                        border: Border.all(color: themeCtrl.line, width: 0.7),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Theme(
                              data: Theme.of(context).copyWith(
                                inputDecorationTheme:
                                    const InputDecorationTheme(
                                  filled: false,
                                  fillColor: Colors.transparent,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                ),
                              ),
                              child: TextField(
                                controller: msgCtrl,
                                focusNode: _msgFocus,
                                cursorColor: SLineColors.accentA,
                                style: TextStyle(
                                    color: themeCtrl.text, fontSize: 16),
                                decoration: InputDecoration(
                                  hintText: 'Сообщение',
                                  hintStyle: TextStyle(color: themeCtrl.muted),
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  filled: false,
                                  fillColor: Colors.transparent,
                                  isDense: true,
                                  contentPadding:
                                      const EdgeInsets.fromLTRB(14, 11, 6, 11),
                                ),
                                minLines: 1,
                                maxLines: 4,
                                textInputAction: TextInputAction.send,
                                onSubmitted: (_) async {
                                  final t = msgCtrl.text.trim();
                                  if (t.isEmpty) return;
                                  msgCtrl.clear();
                                  setState(() => hasText = false);
                                  await _send(type: 'text', content: t);
                                },
                              ),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(Icons.emoji_emotions_outlined,
                                color: themeCtrl.muted, size: 22),
                            onPressed: _showStickers,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (hasText)
                    Material(
                      color: SLineColors.accentA,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () async {
                          final t = msgCtrl.text.trim();
                          if (t.isEmpty) return;
                          msgCtrl.clear();
                          setState(() => hasText = false);
                          await _send(type: 'text', content: t);
                        },
                        child: const SizedBox(
                          width: 42,
                          height: 42,
                          child: Icon(Icons.send_rounded,
                              color: Colors.white, size: 20),
                        ),
                      ),
                    ),
                ] else ...[
                  // Запись: таймер + подсказки
                  Expanded(child: _buildTgRecordingInfo()),
                  if (recordingLocked)
                    TextButton(
                      onPressed: () => _finishAnyRecord(send: false),
                      child: Text('Отмена',
                          style: TextStyle(color: themeCtrl.muted)),
                    ),
                ],
                // Микрофон ВСЕГДА в одном месте Row — жест long-press не обрывается
                if (!hasText || recording) _buildMicCircleButton(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showAttachSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _TgAttachPanel(
        onPhoto: () async {
          Navigator.pop(ctx);
          await _pickAndSendImage();
        },
        onVideo: () async {
          Navigator.pop(ctx);
          await _pickAndSendVideo();
        },
        onFile: () async {
          Navigator.pop(ctx);
          await _pickAndSendFile();
        },
        onGif: () {
          Navigator.pop(ctx);
          _showGifPanel();
        },
        onSticker: () {
          Navigator.pop(ctx);
          _showStickers();
        },
        onPoll: () {
          Navigator.pop(ctx);
          _createPoll();
        },
        onGiftId: (id) {
          Navigator.pop(ctx);
          _sendPaidGift(id);
        },
        onWallet: () {
          Navigator.pop(ctx);
          _openWallet();
        },
        onLocation: () {
          Navigator.pop(ctx);
          _sendLocation();
        },
        onPickAsset: (path, isVideo) async {
          Navigator.pop(ctx);
          _showUploadSnack(isVideo ? 'Загрузка видео…' : 'Загрузка фото…');
          try {
            if (isVideo) {
              final url = await _uploadFile(File(path), 'chat_videos');
              _hideUploadSnack();
              if (url != null) await _send(type: 'video', fileUrl: url);
            } else {
              final url = await _uploadFile(File(path), 'chat_images');
              _hideUploadSnack();
              if (url != null) await _send(type: 'image', fileUrl: url);
            }
          } catch (e) {
            _hideUploadSnack();
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(isVideo
                      ? 'Видео: ${slErrorText(e)}'
                      : 'Фото: ${slErrorText(e)}')));
            }
          }
        },
      ),
    );
  }

  /// Таймер + подсказки во время записи (без своей кнопки — жест на микрофоне)
  Widget _buildTgRecordingInfo() {
    final ms = _recSeconds;
    final sec = (ms / 1000).floor();
    final frac = ((ms % 1000) / 10).floor().toString().padLeft(2, '0');
    final timeStr =
        '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')},$frac';
    return Padding(
      padding: const EdgeInsets.only(left: 8, right: 4),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: Color(0xFFE53935),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(timeStr,
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: themeCtrl.text)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              recordingCancelZone
                  ? 'Отпустите — отмена'
                  : recordingLocked
                      ? 'Запись…'
                      : '← отмена  ·  ↑ закрепить',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: recordingCancelZone
                    ? SLineColors.danger
                    : themeCtrl.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _addMicGlobalRoute() {
    GestureBinding.instance.pointerRouter
        .addGlobalRoute(_handleMicGlobalPointer);
  }

  void _removeMicGlobalRoute() {
    try {
      GestureBinding.instance.pointerRouter
          .removeGlobalRoute(_handleMicGlobalPointer);
    } catch (_) {}
  }

  void _handleMicGlobalPointer(PointerEvent e) {
    if (_micPointer == null || e.pointer != _micPointer) return;
    if (e is PointerMoveEvent) {
      _onMicPointerMove(e);
    } else if (e is PointerUpEvent) {
      _onMicPointerUp(e);
    } else if (e is PointerCancelEvent) {
      _onMicPointerCancel(e);
    }
  }

  void _onMicPointerDown(PointerDownEvent e) {
    if (_micPointer != null) return;
    _micPointer = e.pointer;
    _micOrigin = e.position;
    _micHoldStarted = false;
    _micHoldTimer?.cancel();
    _addMicGlobalRoute(); // трек пальца по всему экрану (вверх/влево)

    // Уже в режиме записи (закреплено) — тап обработаем на up
    if (recording) return;

    // Короткое удержание ~160мс = старт записи; быстрее = переключение режима
    _micHoldTimer = Timer(const Duration(milliseconds: 160), () {
      if (_micPointer == null || recording) return;
      _micHoldStarted = true;
      HapticFeedback.mediumImpact();
      if (circleMode) {
        _startCircleInChat();
      } else {
        _startVoiceRecord();
      }
    });
  }

  void _onMicPointerMove(PointerMoveEvent e) {
    if (_micPointer != e.pointer) return;
    final o = e.position - _micOrigin;

    // Если ещё не стартовали запись, но палец уже уехал — считаем холд
    if (!recording && !_micHoldStarted) {
      if (o.distance > 12) {
        _micHoldTimer?.cancel();
        _micHoldStarted = true;
        HapticFeedback.mediumImpact();
        if (circleMode) {
          _startCircleInChat();
        } else {
          _startVoiceRecord();
        }
      }
      return;
    }

    if (!recording || recordingLocked) return;
    final cancel = o.dx < -50;
    final lock = o.dy < -50 && !cancel;
    if (!mounted) return;
    setState(() {
      _recDrag = o;
      recordingCancelZone = cancel;
      if (lock) {
        recordingLocked = true;
        recordingCancelZone = false;
        HapticFeedback.mediumImpact();
      }
    });
  }

  void _onMicPointerUp(PointerUpEvent e) {
    if (_micPointer != e.pointer) return;
    _micPointer = null;
    _micHoldTimer?.cancel();
    _micHoldTimer = null;
    _removeMicGlobalRoute();

    if (recording) {
      if (recordingLocked) {
        _micHoldStarted = false;
        return;
      }
      final cancel = recordingCancelZone;
      _micHoldStarted = false;
      _finishAnyRecord(send: !cancel);
      return;
    }

    if (!_micHoldStarted) {
      setState(() => circleMode = !circleMode);
      HapticFeedback.selectionClick();
    }
    _micHoldStarted = false;
  }

  void _onMicPointerCancel(PointerCancelEvent e) {
    if (_micPointer != e.pointer) return;
    _micPointer = null;
    _micHoldTimer?.cancel();
    _micHoldTimer = null;
    _removeMicGlobalRoute();
    if (recording && !recordingLocked) {
      _finishAnyRecord(send: false);
    }
    _micHoldStarted = false;
  }

  Widget _buildMicCircleButton() {
    const activeColor = SLineColors.accentA;
    final size = recording ? (recordingLocked ? 56.0 : 64.0) : 44.0;
    final dragOffset = recording && !recordingLocked
        ? Offset(
            _recDrag.dx.clamp(-80.0, 0.0) * 0.25,
            _recDrag.dy.clamp(-100.0, 0.0) * 0.2,
          )
        : Offset.zero;

    return Transform.translate(
      offset: dragOffset,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onMicPointerDown,
        onPointerMove: _onMicPointerMove,
        onPointerUp: _onMicPointerUp,
        onPointerCancel: _onMicPointerCancel,
        child: GestureDetector(
          // Locked: тап = отправить
          onTap: () {
            if (recording && recordingLocked) {
              _finishAnyRecord(send: true);
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: recording
                  ? (recordingCancelZone
                      ? SLineColors.danger
                      : SLineColors.accentA)
                  : Colors.transparent,
              boxShadow: recording
                  ? [
                      BoxShadow(
                        color: (recordingCancelZone
                                ? SLineColors.danger
                                : SLineColors.accentA)
                            .withValues(alpha: 0.35),
                        blurRadius: 14,
                        spreadRadius: 1,
                      ),
                    ]
                  : null,
            ),
            child: recording
                ? Icon(
                    recordingLocked
                        ? Icons.send_rounded
                        : (recordingCancelZone
                            ? Icons.delete_outline_rounded
                            : (circleMode
                                ? Icons.radio_button_checked
                                : Icons.mic_rounded)),
                    color: Colors.white,
                    size: recordingLocked ? 24 : 28,
                  )
                : AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    switchInCurve: Curves.easeOutBack,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, anim) {
                      return RotationTransition(
                        turns: Tween<double>(begin: 0.75, end: 1.0)
                            .animate(anim),
                        child: ScaleTransition(
                          scale: anim,
                          child: FadeTransition(opacity: anim, child: child),
                        ),
                      );
                    },
                    child: Icon(
                      circleMode
                          ? Icons.radio_button_checked
                          : Icons.mic_none_rounded,
                      key: ValueKey(circleMode ? 'circle' : 'mic'),
                      color: activeColor,
                      size: 26,
                    ),
                  ),
          ),
        ),
      ),
    );
  }


  void _searchInChat() {
    final q = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Поиск в чате'),
        content: TextField(
          controller: q,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Текст сообщения'),
          onSubmitted: (_) => Navigator.pop(ctx, q.text.trim()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, q.text.trim()),
              child: const Text('Найти')),
        ],
      ),
    ).then((query) {
      if (query is! String || query.isEmpty) return;
      final qLow = query.toLowerCase();
      final hits = messages
          .where((m) => m.content.toLowerCase().contains(qLow))
          .toList();
      if (!mounted) return;
      if (hits.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Ничего не найдено')));
        return;
      }
      showModalBottomSheet(
        context: context,
        backgroundColor: themeCtrl.panel,
        builder: (c) => ListView.builder(
          shrinkWrap: true,
          itemCount: hits.length.clamp(0, 30),
          itemBuilder: (_, i) {
            final m = hits[i];
            return ListTile(
              title: Text(m.content,
                  maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(m.timeLabel),
              onTap: () {
                Navigator.pop(c);
                final idx = messages.indexWhere((x) => x.id == m.id);
                if (idx >= 0 && scrollCtrl.hasClients) {
                  // приблизительно к концу списка
                  final ratio = messages.isEmpty
                      ? 0.0
                      : idx / messages.length;
                  scrollCtrl.jumpTo(
                      scrollCtrl.position.maxScrollExtent * ratio);
                }
              },
            );
          },
        ),
      );
    });
  }

  Future<void> _startCall({required bool audioOnly}) async {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Звонки временно отключены')),
    );
  }

  
  Future<int> _getScoins() async {
    return SCoin.balance(widget.user.uid);
  }

  Future<void> _setScoins(int n) async {
    await SCoin.setBalance(widget.user.uid, n);
  }

  Future<List<Map<String, dynamic>>> _loadMyStickerPacks() async {
    final uid = widget.user.uid;
    final installed = await FirebaseDatabase.instance.ref('user_sticker_packs/$uid').get();
    final ids = <String>{};
    if (installed.exists && installed.value is Map) {
      for (final e in (installed.value as Map).entries) {
        ids.add(e.key.toString());
      }
    }
    try {
      final owned = await FirebaseDatabase.instance
          .ref('sticker_packs')
          .orderByChild('owner_id')
          .equalTo(uid)
          .get();
      if (owned.exists && owned.value is Map) {
        for (final e in (owned.value as Map).entries) {
          ids.add(e.key.toString());
        }
      }
    } catch (_) {}
    final out = <Map<String, dynamic>>[];
    for (final id in ids) {
      final s = await FirebaseDatabase.instance.ref('sticker_packs/$id').get();
      if (s.exists && s.value is Map) {
        final m = Map<String, dynamic>.from(s.value as Map);
        m['id'] = id;
        out.add(m);
      }
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> _loadStoreStickerPacks() async {
    final out = <Map<String, dynamic>>[];
    try {
      final s = await FirebaseDatabase.instance
          .ref('sticker_packs')
          .orderByChild('is_public')
          .equalTo(true)
          .limitToLast(50)
          .get();
      if (s.exists && s.value is Map) {
        for (final e in (s.value as Map).entries) {
          final m = Map<String, dynamic>.from(e.value as Map);
          m['id'] = e.key.toString();
          out.add(m);
        }
      }
    } catch (_) {}
    out.sort((a, b) => ((b['created_at'] as num?)?.toInt() ?? 0)
        .compareTo((a['created_at'] as num?)?.toInt() ?? 0));
    return out;
  }

  String _packPreview(Map<String, dynamic> p) {
    final st = p['stickers'];
    if (st is Map && st.isNotEmpty) {
      final first = st.values.first;
      if (first is String) return first;
      if (first is Map && first['url'] != null) return first['url'].toString();
    }
    return '';
  }

  Future<void> _createStickerPackFromGallery() async {
    try {
      final files = await ImagePicker().pickMultiImage(imageQuality: 85);
      if (files.isEmpty) return;
      final titleCtrl = TextEditingController(text: 'Мой пак');
      final title = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Название набора'),
          content: TextField(controller: titleCtrl, decoration: const InputDecoration(hintText: 'Мой пак')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
            TextButton(onPressed: () => Navigator.pop(c, titleCtrl.text.trim()), child: const Text('Создать')),
          ],
        ),
      );
      if (title == null || title.isEmpty) return;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Загрузка стикеров…')));
      final stickers = <String, dynamic>{};
      for (var i = 0; i < files.length; i++) {
        final bytes = await files[i].readAsBytes();
        String? url;
        try {
          // Prefer existing B2 upload helper if present in project
          if (false) {}
        } catch (_) {}
        // data URI for small stickers as fallback (works offline in chat)
        final b64 = base64Encode(bytes);
        final mime = files[i].path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
        url = 'data:$mime;base64,$b64';
        // try upload via http to worker/B2 if available
        try {
          // keep data url — many SLine media paths accept http; data works for private packs
        } catch (_) {}
        stickers['s${DateTime.now().millisecondsSinceEpoch}_$i'] = {
          'url': url,
          't': DateTime.now().millisecondsSinceEpoch,
        };
      }
      if (stickers.isEmpty) return;
      final ref = FirebaseDatabase.instance.ref('sticker_packs').push();
      await ref.set({
        'owner_id': widget.user.uid,
        'title': title,
        'is_public': false,
        'stickers': stickers,
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'sticker_count': stickers.length,
      });
      await FirebaseDatabase.instance
          .ref('user_sticker_packs/${widget.user.uid}/${ref.key}')
          .set({'t': DateTime.now().millisecondsSinceEpoch, 'installed': true, 'owned': true});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Приватный набор «$title» создан (${stickers.length})')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Пак: $e')));
      }
    }
  }

  Future<void> _publishStickerPack(String packId) async {
    const cost = 50;
    final uid = widget.user.uid;
    final snap = await FirebaseDatabase.instance.ref('sticker_packs/$packId').get();
    if (!snap.exists || snap.value is! Map) return;
    final p = Map<String, dynamic>.from(snap.value as Map);
    if (p['owner_id']?.toString() != uid) return;
    if (p['is_public'] == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Уже публичный')));
      }
      return;
    }
    final bal = await SCoin.balance(uid);
    if (bal < cost) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Нужно $cost SCoin (у вас $bal)')),
        );
      }
      return;
    }
    final spent = await SCoin.spend(uid, cost);
    if (!spent) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось списать SCoin')),
        );
      }
      return;
    }
    await FirebaseDatabase.instance.ref('sticker_packs/$packId').update({
      'is_public': true,
      'published_at': DateTime.now().millisecondsSinceEpoch,
      'publish_cost': cost,
    });
    try {
      await FirebaseDatabase.instance.ref('slcoin_tx/$uid').push().set({
        'type': 'sticker_publish',
        'amount': -cost,
        'pack_id': packId,
        't': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('В магазине (−50 SCoin)')),
      );
    }
  }

  void _showStickers() {
    showModalBottomSheet(
      context: context,
      backgroundColor: themeCtrl.hover,
      isScrollControlled: true,
      builder: (ctx) {
        var tab = 0; // 0 mine 1 store 2 create
        return StatefulBuilder(builder: (ctx, setSt) {
          return SizedBox(
            height: MediaQuery.of(context).size.height * 0.62,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Row(children: [
                  const Text('Стикеры',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  ChoiceChip(
                    label: const Text('Мои'),
                    selected: tab == 0,
                    onSelected: (_) => setSt(() => tab = 0),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('Магазин'),
                    selected: tab == 1,
                    onSelected: (_) => setSt(() => tab = 1),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('Создать'),
                    selected: tab == 2,
                    onSelected: (_) => setSt(() => tab = 2),
                  ),
                ]),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: tab == 2
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Пак из галереи будет только у вас. Друзьям можно отправить набор в чат. В магазин — за 50 SCoin.',
                              style: TextStyle(color: themeCtrl.muted),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: () async {
                                Navigator.pop(ctx);
                                await _createStickerPackFromGallery();
                              },
                              icon: const Icon(Icons.add_photo_alternate_outlined),
                              label: const Text('Выбрать фото и создать пак'),
                              style: FilledButton.styleFrom(
                                  backgroundColor: SLineColors.accentA),
                            ),
                          ],
                        ),
                      )
                    : FutureBuilder<List<Map<String, dynamic>>>(
                        future: tab == 0
                            ? _loadMyStickerPacks()
                            : _loadStoreStickerPacks(),
                        builder: (c, snap) {
                          if (!snap.hasData) {
                            return const Center(child: CircularProgressIndicator());
                          }
                          final packs = snap.data!;
                          if (packs.isEmpty) {
                            return Padding(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    tab == 0
                                        ? 'Нет наборов'
                                        : 'Магазин пуст',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700, fontSize: 16),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    tab == 0
                                        ? 'Загляните в магазин или создайте свой приватный пак.'
                                        : 'Опубликуйте набор за 50 SCoin — его увидят все.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: themeCtrl.muted),
                                  ),
                                  if (tab == 0) ...[
                                    const SizedBox(height: 14),
                                    FilledButton(
                                      onPressed: () => setSt(() => tab = 1),
                                      style: FilledButton.styleFrom(
                                          backgroundColor: SLineColors.accentA),
                                      child: const Text('Открыть магазин'),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          }
                          return ListView.builder(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            itemCount: packs.length,
                            itemBuilder: (_, i) {
                              final p = packs[i];
                              final prev = _packPreview(p);
                              final count = (p['stickers'] is Map)
                                  ? (p['stickers'] as Map).length
                                  : (p['sticker_count'] as num?)?.toInt() ?? 0;
                              final pub = p['is_public'] == true;
                              return ListTile(
                                leading: prev.isNotEmpty
                                    ? Image.network(prev,
                                        width: 48,
                                        height: 48,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            const Text('🙂', style: TextStyle(fontSize: 28)))
                                    : const Text('🙂', style: TextStyle(fontSize: 28)),
                                title: Text(p['title']?.toString() ?? 'Pack'),
                                subtitle: Text(
                                    '${pub ? 'Публичный' : 'Приватный'} · $count шт.'),
                                trailing: tab == 1
                                    ? TextButton(
                                        child: const Text('Добавить'),
                                        onPressed: () async {
                                          await FirebaseDatabase.instance
                                              .ref(
                                                  'user_sticker_packs/${widget.user.uid}/${p['id']}')
                                              .set({
                                            't': DateTime.now()
                                                .millisecondsSinceEpoch,
                                            'installed': true,
                                          });
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(const SnackBar(
                                                    content: Text(
                                                        'Набор добавлен')));
                                          }
                                        },
                                      )
                                    : null,
                                onTap: () async {
                                  // open pack stickers grid
                                  final st = p['stickers'];
                                  if (st is! Map || st.isEmpty) return;
                                  final urls = <String>[];
                                  for (final v in st.values) {
                                    if (v is String) {
                                      urls.add(v);
                                    } else if (v is Map && v['url'] != null) {
                                      urls.add(v['url'].toString());
                                    }
                                  }
                                  if (!ctx.mounted) return;
                                  await showModalBottomSheet(
                                    context: ctx,
                                    backgroundColor: themeCtrl.hover,
                                    builder: (c2) => Column(
                                      children: [
                                        ListTile(
                                          title: Text(p['title']?.toString() ?? 'Pack'),
                                          trailing: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (p['owner_id']?.toString() ==
                                                      widget.user.uid &&
                                                  p['is_public'] != true)
                                                TextButton(
                                                  onPressed: () async {
                                                    Navigator.pop(c2);
                                                    Navigator.pop(ctx);
                                                    await _publishStickerPack(
                                                        p['id'].toString());
                                                  },
                                                  child: const Text('В магазин 50'),
                                                ),
                                              TextButton(
                                                onPressed: () async {
                                                  Navigator.pop(c2);
                                                  Navigator.pop(ctx);
                                                  await _send(
                                                    type: 'sticker_pack',
                                                    content:
                                                        'Набор: ${p['title'] ?? 'Pack'}',
                                                    fileUrl: p['id'].toString(),
                                                  );
                                                },
                                                child: const Text('В чат'),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Expanded(
                                          child: GridView.builder(
                                            padding: const EdgeInsets.all(8),
                                            gridDelegate:
                                                const SliverGridDelegateWithFixedCrossAxisCount(
                                                    crossAxisCount: 4,
                                                    crossAxisSpacing: 8,
                                                    mainAxisSpacing: 8),
                                            itemCount: urls.length,
                                            itemBuilder: (_, j) {
                                              final u = urls[j];
                                              return InkWell(
                                                onTap: () async {
                                                  Navigator.pop(c2);
                                                  Navigator.pop(ctx);
                                                  await _send(
                                                      type: 'sticker',
                                                      fileUrl: u,
                                                      content: '');
                                                },
                                                child: Image.network(u,
                                                    fit: BoxFit.contain,
                                                    errorBuilder: (_, __, ___) =>
                                                        const Center(
                                                            child: Text('🙂',
                                                                style: TextStyle(
                                                                    fontSize:
                                                                        32)))),
                                              );
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              );
                            },
                          );
                        },
                      ),
              ),
            ]),
          );
        });
      },
    );
  }


  void _showGifPanel() {
    showModalBottomSheet(
      context: context,
      backgroundColor: themeCtrl.panel,
      isScrollControlled: true,
      builder: (ctx) => _GifPickerSheet(
        onPick: (url) {
          Navigator.pop(ctx);
          _send(type: 'gif', fileUrl: url, content: '');
        },
      ),
    );
  }


  Future<void> _toggleReaction(ChatMessage m, String emoji) async {
    try {
      final ref = chatMsgsRef(widget.chatKey).child(m.id).child('reactions');
      final snap = await ref.get();
      final map = <String, dynamic>{};
      if (snap.exists && snap.value is Map) {
        map.addAll(Map<String, dynamic>.from(snap.value as Map));
      }
      final uid = widget.user.uid;
      final list = <String>[];
      final cur = map[emoji];
      if (cur is List) {
        list.addAll(cur.map((e) => e.toString()));
      } else if (cur is Map) {
        list.addAll(cur.keys.map((e) => e.toString()));
      }
      // снять свою реакцию с других эмодзи
      for (final k in map.keys.toList()) {
        final v = map[k];
        if (v is List) {
          final filtered = v.map((e) => e.toString()).where((id) => id != uid).toList();
          if (filtered.isEmpty) {
            map.remove(k);
          } else {
            map[k] = filtered;
          }
        } else if (v is Map) {
          final mm = Map<String, dynamic>.from(v);
          mm.remove(uid);
          if (mm.isEmpty) {
            map.remove(k);
          } else {
            map[k] = mm;
          }
        }
      }
      if (list.contains(uid)) {
        // уже стояла — убрать
        map.remove(emoji);
      } else {
        map[emoji] = [...list.where((id) => id != uid), uid];
      }
      await ref.set(map.isEmpty ? null : map);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
      }
    }
  }

  Future<void> _createPoll() async {
    final qCtrl = TextEditingController();
    final o1 = TextEditingController();
    final o2 = TextEditingController();
    final o3 = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Опрос'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: qCtrl, decoration: const InputDecoration(labelText: 'Вопрос')),
            const SizedBox(height: 8),
            TextField(controller: o1, decoration: const InputDecoration(labelText: 'Вариант 1')),
            const SizedBox(height: 8),
            TextField(controller: o2, decoration: const InputDecoration(labelText: 'Вариант 2')),
            const SizedBox(height: 8),
            TextField(controller: o3, decoration: const InputDecoration(labelText: 'Вариант 3 (необяз.)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Создать')),
        ],
      ),
    );
    if (ok != true) return;
    final q = qCtrl.text.trim();
    final opts = [o1.text.trim(), o2.text.trim(), o3.text.trim()]
        .where((e) => e.isNotEmpty)
        .toList();
    if (q.isEmpty || opts.length < 2) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Нужны вопрос и минимум 2 варианта')));
      }
      return;
    }
    final poll = {
      'q': q,
      'opts': opts.map((t) => {'t': t, 'votes': <String>[]}).toList(),
    };
    await _send(type: 'poll', content: jsonEncode(poll));
  }

  Future<void> _sendPaidGift(String giftId) async {
    if (_isGroupOrChannel) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Подарки доступны только в личных чатах')));
      }
      return;
    }
    final def = SLineGifts.byId(giftId);
    if (def == null) return;
    await _send(type: 'gift', gift: def);
  }

  Future<void> _openGiftDetail(ChatMessage m, GiftInfo info,
      {required bool isMine}) async {
    final uid = widget.user.uid;
    final instanceId = info.instanceId;
    final canManage = !isMine &&
        instanceId.isNotEmpty &&
        instanceId != 'legacy' &&
        m.senderId != uid;
    var exists = false;
    if (canManage) {
      try {
        final snap = await FirebaseDatabase.instance
            .ref('user_gifts/$uid/$instanceId')
            .get();
        exists = snap.exists;
      } catch (_) {}
    }
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      backgroundColor: themeCtrl.panel,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: themeCtrl.muted.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 16),
                Text(info.emoji, style: const TextStyle(fontSize: 72)),
                const SizedBox(height: 8),
                Text(info.title,
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: themeCtrl.text)),
                const SizedBox(height: 4),
                Text(
                    '${info.collectible ? 'Коллекционный · ' : ''}${info.cost} SCoin · продажа ${info.refund} SCoin',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: themeCtrl.muted, fontSize: 13)),
                const SizedBox(height: 20),
                if (canManage && exists) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: () async {
                        Navigator.pop(ctx);
                        final refund =
                            await sellOwnedGiftMobile(uid, instanceId);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(refund == null
                                ? 'Не удалось продать подарок (возможно, он уже продан)'
                                : 'Продано за $refund SCoin')));
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: SLineColors.accentA,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text('Продать за ${info.refund} SCoin'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: TextButton(
                      onPressed: () async {
                        Navigator.pop(ctx);
                        try {
                          await FirebaseDatabase.instance
                              .ref('user_gifts/$uid/$instanceId/visible')
                              .set(false);
                        } catch (_) {}
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Скрыто в профиле')));
                      },
                      child: const Text('Скрыть в профиле'),
                    ),
                  ),
                ] else
                  Text(
                    isMine
                        ? 'Вы отправили этот подарок'
                        : (canManage
                            ? 'Подарок уже продан или недоступен'
                            : 'Подарок из старого сообщения'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: themeCtrl.muted),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openWallet() async {
    final uid = widget.user.uid;
    await SCoin.ensureStarter(uid);
    final claimed = await claimIncomingTransfers(uid);
    var bal = await SCoin.balance(uid);
    if (!mounted) return;
    if (claimed > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Получено переводов: $claimed SCoin')));
    }
    await showModalBottomSheet(
      context: context,
      backgroundColor: themeCtrl.panel,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx, setS) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: themeCtrl.muted.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Кошелёк',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: themeCtrl.text)),
                  const SizedBox(height: 4),
                  Text('Внутренняя валюта SCoin',
                      style:
                          TextStyle(fontSize: 13, color: themeCtrl.muted)),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1E3A8A), Color(0xFF3B82F6)],
                      ),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: const Text('S',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w900)),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Баланс',
                                style: TextStyle(
                                    color: Colors.white70, fontSize: 13)),
                            Text('$bal SCoin',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 26,
                                    fontWeight: FontWeight.w800)),
                          ],
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: () async {
                        final peer = widget.peer;
                        if (_isGroupOrChannel) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Переводы доступны только в личных чатах')),
                          );
                          return;
                        }
                        if (peer.isSaved || peer.id == uid) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content:
                                    Text('Нельзя перевести SCoin самому себе')),
                          );
                          return;
                        }
                        final amountC = TextEditingController();
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (dCtx) => AlertDialog(
                            title: Text('Перевод ${peer.displayName}'),
                            content: TextField(
                              controller: amountC,
                              keyboardType: TextInputType.number,
                              autofocus: true,
                              decoration: const InputDecoration(
                                  labelText: 'Сумма SCoin'),
                            ),
                            actions: [
                              TextButton(
                                  onPressed: () =>
                                      Navigator.pop(dCtx, false),
                                  child: const Text('Отмена')),
                              TextButton(
                                  onPressed: () =>
                                      Navigator.pop(dCtx, true),
                                  child: const Text('Перевести')),
                            ],
                          ),
                        );
                        if (ok != true) return;
                        final n = int.tryParse(amountC.text.trim()) ?? 0;
                        if (n <= 0) return;
                        final fromName = widget.myProfile?.displayName ??
                            widget.user.email ??
                            'User';
                        final txId = await sendScoinTransferPending(
                          fromUid: uid,
                          fromName: fromName,
                          toUid: peer.id,
                          amount: n,
                        );
                        if (txId == null) {
                          final b = await SCoin.balance(uid);
                          if (mounted) {
                            setS(() => bal = b);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text(b < n
                                      ? 'Недостаточно SCoin (у вас $b)'
                                      : 'Не удалось выполнить перевод')),
                            );
                          }
                          return;
                        }
                        final sent = await _send(
                            type: 'text', content: '💸 Перевод $n SCoin');
                        if (!sent) {
                          await cancelScoinTransferPending(
                            fromUid: uid,
                            toUid: peer.id,
                            txId: txId,
                            amount: n,
                          );
                          final b = await SCoin.balance(uid);
                          if (mounted) setS(() => bal = b);
                          return;
                        }
                        final b = await SCoin.balance(uid);
                        if (mounted) {
                          setS(() => bal = b);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content: Text('Переведено $n SCoin')),
                          );
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: SLineColors.accentA,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const Text('Перевести SCoin'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Перевод поступит получателю автоматически при входе в приложение.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: themeCtrl.muted),
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Закрыть'),
                  ),
                ],
              ),
            ),
          );
        });
      },
    );
  }

  Future<void> _sendLocation() async {
    try {
      final perm = await Permission.locationWhenInUse.request();
      if (!perm.isGranted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Нужен доступ к геолокации')),
          );
        }
        return;
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Определение координат…')),
        );
      }
      // Без geolocator: через Android LocationManager через platform — 
      // используем упрощённый способ через last known via permission_handler + http IP geo fallback
      double? lat;
      double? lng;
      try {
        // IP-based approximate location (работает без GPS-пакета)
        final res = await http.get(Uri.parse('https://ipapi.co/json/'));
        if (res.statusCode == 200) {
          final j = jsonDecode(res.body) as Map<String, dynamic>;
          lat = (j['latitude'] as num?)?.toDouble();
          lng = (j['longitude'] as num?)?.toDouble();
        }
      } catch (_) {}
      if (lat == null || lng == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось получить координаты')),
          );
        }
        return;
      }
      final mapsUrl =
          'https://www.google.com/maps?q=$lat,$lng';
      final content = jsonEncode({
        'lat': lat,
        'lng': lng,
        'url': mapsUrl,
        'label': 'Моя геопозиция',
      });
      await _send(type: 'location', content: content, fileUrl: mapsUrl);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Гео: $e')));
      }
    }
  }

  Future<void> _votePoll(ChatMessage m, int index) async {
    try {
      final poll = jsonDecode(m.content) as Map<String, dynamic>;
      final opts = (poll['opts'] as List?) ?? [];
      final uid = widget.user.uid;
      for (final o in opts) {
        if (o is! Map) continue;
        final votes = <String>[];
        final raw = o['votes'];
        if (raw is List) votes.addAll(raw.map((e) => e.toString()));
        o['votes'] = votes.where((v) => v != uid).toList();
      }
      if (index >= 0 && index < opts.length && opts[index] is Map) {
        final votes = List<String>.from(
            ((opts[index] as Map)['votes'] as List?)?.map((e) => e.toString()) ??
                []);
        votes.add(uid);
        (opts[index] as Map)['votes'] = votes;
      }
      poll['opts'] = opts;
      await chatMsgsRef(widget.chatKey)
          .child(m.id)
          .update({'content': jsonEncode(poll)});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  // ── Выделение сообщений (long-press) ───────────────────────
  void _exitMsgSelection() {
    if (!_selecting && _selectedMsgIds.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selecting = false;
      _selectedMsgIds.clear();
    });
  }

  List<ChatMessage> _selectedMessagesInOrder() {
    final all = [...messages, ...pendingLocal];
    return all.where((m) => _selectedMsgIds.contains(m.id)).toList();
  }

  Future<void> _copySelectedMessages() async {
    final sel = _selectedMessagesInOrder();
    final texts = <String>[];
    for (final m in sel) {
      final raw = sanitizeChatText(m.content).trim();
      final t = raw.isNotEmpty ? raw : (m.fileUrl ?? m.type).trim();
      if (t.isNotEmpty) texts.add(t);
    }
    if (texts.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: texts.join('\n')));
    if (!mounted) return;
    _exitMsgSelection();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(texts.length <= 1
              ? 'Скопировано'
              : 'Скопировано сообщений: ${texts.length}')),
    );
  }

  Future<void> _deleteSelectedMessages() async {
    final ids = Set<String>.from(_selectedMsgIds);
    final all = [...messages, ...pendingLocal];
    final sel = all.where((m) => ids.contains(m.id)).toList();
    Object? lastErr;
    final removed = <String>{};
    for (final m in sel) {
      final mine = m.senderId == widget.user.uid && !m.fromSline;
      if (mine) {
        try {
          await chatMsgsRef(widget.chatKey).child(m.id).remove();
          removed.add(m.id);
        } catch (e) {
          lastErr = e;
        }
      } else {
        // Чужие сообщения убираем только у себя (как в меню сообщения).
        removed.add(m.id);
      }
    }
    if (!mounted) return;
    setState(() {
      messages = messages.where((m) => !removed.contains(m.id)).toList();
      pendingLocal.removeWhere((m) => removed.contains(m.id));
      _selecting = false;
      _selectedMsgIds.clear();
    });
    final msg = lastErr != null
        ? permissionHelp(lastErr)
        : (removed.length <= 1
            ? 'Сообщение удалено'
            : 'Удалено сообщений: ${removed.length}');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _replyToSelectedMessage() {
    final sel = _selectedMessagesInOrder();
    if (sel.isEmpty) return;
    final target = sel.first;
    final focus = _msgFocus;
    _exitMsgSelection();
    setState(() => replyTo = target);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focus.requestFocus();
    });
  }

  Widget _msgSelAction(
    IconData icon,
    String label,
    VoidCallback? onTap, {
    bool danger = false,
  }) {
    final enabled = onTap != null;
    final base = danger ? SLineColors.danger : SLineColors.accentA;
    final color = enabled ? base : themeCtrl.muted.withValues(alpha: 0.4);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 24),
              const SizedBox(height: 2),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: color)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionBar() {
    final count = _selectedMessagesInOrder().length;
    return Container(
      decoration: BoxDecoration(
        color: (themeCtrl.light ? Colors.white : const Color(0xFF17212B))
            .withValues(alpha: 0.97),
        border: Border(top: BorderSide(color: themeCtrl.line, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: Row(children: [
            _msgSelAction(
              Icons.reply_rounded,
              'Ответить',
              count == 1 ? _replyToSelectedMessage : null,
            ),
            _msgSelAction(
              Icons.copy_rounded,
              'Копировать',
              count > 0 ? _copySelectedMessages : null,
            ),
            _msgSelAction(
              Icons.delete_outline_rounded,
              'Удалить',
              count > 0 ? _deleteSelectedMessages : null,
              danger: true,
            ),
          ]),
        ),
      ),
    );
  }

  void _msgMenu(ChatMessage m, bool me, {Offset? pos}) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Реакции — влезают в ширину
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    color: themeCtrl.light
                        ? Colors.white
                        : const Color(0xFF2A2F38),
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withValues(alpha: 0.15),
                          blurRadius: 10)
                    ],
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final em in ChatMessage.reactionEmojis)
                          InkWell(
                            onTap: () {
                              Navigator.pop(ctx);
                              _toggleReaction(m, em);
                            },
                            borderRadius: BorderRadius.circular(20),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              child: Text(em,
                                  style: const TextStyle(fontSize: 28)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: themeCtrl.light
                        ? Colors.white
                        : const Color(0xFF2A2F38),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _menuTile(Icons.reply_rounded, 'Ответить', () {
                        Navigator.pop(ctx);
                        setState(() => replyTo = m);
                        Future.microtask(() =>
                            FocusScope.of(context).requestFocus(_msgFocus));
                      }),
                      _menuTile(Icons.copy_rounded, 'Копировать текст', () {
                        Navigator.pop(ctx);
                        final text = sanitizeChatText(m.content.isNotEmpty
                            ? m.content
                            : (m.fileUrl ?? m.type));
                        Clipboard.setData(ClipboardData(text: text));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Скопировано')),
                        );
                      }),
                      _menuTile(Icons.push_pin_outlined, 'Закрепить', () {
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text('Закреплено (локально)')),
                        );
                      }),
                      _menuTile(Icons.forward_rounded, 'Переслать', () {
                        Navigator.pop(ctx);
                      }),
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.delete_outline,
                            color: SLineColors.danger),
                        title: Text(
                          me ? 'Удалить' : 'Удалить у себя',
                          style: const TextStyle(color: SLineColors.danger),
                        ),
                        onTap: () async {
                          Navigator.pop(ctx);
                          if (me) {
                            try {
                              await chatMsgsRef(widget.chatKey)
                                  .child(m.id)
                                  .remove();
                            } catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                      content: Text(permissionHelp(e))),
                                );
                              }
                            }
                          } else {
                            setState(() {
                              messages = messages
                                  .where((x) => x.id != m.id)
                                  .toList();
                            });
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _menuTile(IconData icon, String title, VoidCallback onTap) {
    return ListTile(
      dense: true,
      leading: Icon(icon, color: themeCtrl.text, size: 22),
      title: Text(title, style: const TextStyle(fontSize: 15)),
      onTap: onTap,
    );
  }

  /// Вкладки Избранного (Чаты / Медиа / Файлы / Голосовые / GIF) как в TG
  void _openSavedTabs() {
    final media = messages
        .where((m) =>
            m.type == 'image' ||
            m.type == 'video' ||
            m.type == 'gif' ||
            m.type == 'sticker')
        .toList()
        .reversed
        .toList();
    final files = messages.where((m) => m.type == 'file').toList().reversed.toList();
    final voices = messages
        .where((m) => m.type == 'voice' || m.type == 'circle')
        .toList()
        .reversed
        .toList();
    final gifs = messages.where((m) => m.type == 'gif').toList().reversed.toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: themeCtrl.panel,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) {
        return DefaultTabController(
          length: 5,
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.72,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: themeCtrl.muted.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 8),
                Text('Избранное · ${messages.length}',
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: themeCtrl.text)),
                TabBar(
                  isScrollable: true,
                  labelColor: SLineColors.accentA,
                  unselectedLabelColor: themeCtrl.muted,
                  indicatorColor: SLineColors.accentA,
                  tabs: [
                    Tab(text: 'Сообщения'),
                    Tab(text: 'Медиа (${media.length})'),
                    Tab(text: 'Файлы (${files.length})'),
                    Tab(text: 'Голос (${voices.length})'),
                    Tab(text: 'GIF (${gifs.length})'),
                  ],
                ),
                Expanded(
                  child: TabBarView(children: [
                    ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: messages.length,
                      itemBuilder: (_, i) {
                        final m = messages[messages.length - 1 - i];
                        return ListTile(
                          dense: true,
                          title: Text(
                            m.content.isNotEmpty
                                ? m.content
                                : m.type,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(m.timeLabel,
                              style: TextStyle(
                                  fontSize: 11, color: themeCtrl.muted)),
                        );
                      },
                    ),
                    media.isEmpty
                        ? Center(
                            child: Text('Нет медиа',
                                style: TextStyle(color: themeCtrl.muted)))
                        : GridView.builder(
                            padding: const EdgeInsets.all(8),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              mainAxisSpacing: 4,
                              crossAxisSpacing: 4,
                            ),
                            itemCount: media.length,
                            itemBuilder: (_, i) {
                              final m = media[i];
                              final u = (m.fileUrl ?? '').trim();
                              return GestureDetector(
                                onTap: () {
                                  Navigator.pop(ctx);
                                  if (u.isNotEmpty) {
                                    _openMediaViewer(u,
                                        isVideo: m.type == 'video');
                                  }
                                },
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: u.isEmpty
                                      ? Container(color: themeCtrl.input)
                                      : _DlImage(
                                          url: u,
                                          fit: BoxFit.cover,
                                        ),
                                ),
                              );
                            },
                          ),
                    files.isEmpty
                        ? Center(
                            child: Text('Нет файлов',
                                style: TextStyle(color: themeCtrl.muted)))
                        : ListView.builder(
                            itemCount: files.length,
                            itemBuilder: (_, i) {
                              final m = files[i];
                              return ListTile(
                                leading: const Icon(Icons.insert_drive_file),
                                title: Text(m.content.isNotEmpty
                                    ? m.content
                                    : 'Файл'),
                                subtitle: Text(m.timeLabel),
                              );
                            },
                          ),
                    voices.isEmpty
                        ? Center(
                            child: Text('Нет голосовых',
                                style: TextStyle(color: themeCtrl.muted)))
                        : ListView.builder(
                            itemCount: voices.length,
                            itemBuilder: (_, i) {
                              final m = voices[i];
                              return ListTile(
                                leading: Icon(
                                    m.type == 'circle'
                                        ? Icons.radio_button_checked
                                        : Icons.mic),
                                title: Text(m.type == 'circle'
                                    ? 'Видеокружок'
                                    : 'Голосовое'),
                                subtitle: Text(m.timeLabel),
                                onTap: () => _playVoice(m),
                              );
                            },
                          ),
                    gifs.isEmpty
                        ? Center(
                            child: Text('Нет GIF',
                                style: TextStyle(color: themeCtrl.muted)))
                        : GridView.builder(
                            padding: const EdgeInsets.all(8),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              mainAxisSpacing: 4,
                              crossAxisSpacing: 4,
                            ),
                            itemCount: gifs.length,
                            itemBuilder: (_, i) {
                              final m = gifs[i];
                              final u = (m.fileUrl ?? '').trim();
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: u.isEmpty
                                    ? Container(color: themeCtrl.input)
                                    : _DlImage(url: u, fit: BoxFit.cover),
                              );
                            },
                          ),
                  ]),
                ),
              ],
            ),
          ),
        );
      },
    );
  }


  Widget _mediaError(String url, bool me) {
    final short = url.length > 40 ? '${url.substring(0, 40)}…' : url;
    return Container(
      width: 180,
      height: 100,
      color: Colors.black26,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Text(
        'Медиа недоступно\n$short',
        textAlign: TextAlign.center,
        style: TextStyle(
            fontSize: 11,
            color: me ? Colors.white70 : themeCtrl.muted),
      ),
    );
  }

  Widget _body(ChatMessage m, bool me) {
    switch (m.type) {
      case 'image':
      case 'gif':
      case 'sticker':
        final url = normalizeMediaUrl(m.fileUrl ?? '');
        if (url.isEmpty) {
          return Text(m.content.isEmpty ? 'медиа' : m.content,
              style: TextStyle(color: me ? Colors.white : themeCtrl.text));
        }
        final w = m.type == 'sticker' ? 120.0 : 240.0;
        final isGif = m.type == 'gif';
        Widget media;
        if (url.startsWith('data:image/svg') ||
            url.contains('data:image/svg+xml')) {
          // SVG с веба — мягкая заглушка, не «битый» URL
          media = Container(
            width: w,
            height: w * 0.7,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.black12,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.image_outlined,
                size: 40,
                color: me ? Colors.white54 : themeCtrl.muted),
          );
        } else if (url.startsWith('data:image')) {
          try {
            final comma = url.indexOf(',');
            if (comma < 0) throw Exception('bad data uri');
            final payload = url.substring(comma + 1);
            final meta = url.substring(0, comma).toLowerCase();
            final bytes = meta.contains(';base64')
                ? base64Decode(payload)
                : Uint8List.fromList(payload.codeUnits);
            media = ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(
                bytes,
                width: w,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, __, ___) => _mediaError(url, me),
              ),
            );
          } catch (_) {
            media = _mediaError(url, me);
          }
        } else {
          media = ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: _DlImage(
              url: url,
              width: w,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _mediaError(url, me),
            ),
          );
        }
        media = Stack(
          clipBehavior: Clip.none,
          children: [
            media,
            if (isGif)
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text('GIF',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            // Время внизу справа поверх фото (как в TG)
            if (m.timeLabel.isNotEmpty)
              Positioned(
                right: 6,
                bottom: 6,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    m.timeLabel,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w500),
                  ),
                ),
              ),
          ],
        );
        return GestureDetector(
          onTap: _selecting ? null : () => _openMediaViewer(url, isVideo: false),
          child: media,
        );
      case 'voice':
        final playing = playingId == m.id;
        final bars = List<double>.generate(28, (i) {
          final h = ((m.id.hashCode * (i + 3)) % 17) / 17.0;
          return 0.25 + h * 0.75;
        });
        return InkWell(
          onTap: _selecting ? null : () => _playVoice(m),
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            width: 200,
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: me
                        ? Colors.white.withValues(alpha: 0.95)
                        : SLineColors.accentA,
                  ),
                  child: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: me ? SLineColors.accentA : Colors.white,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 28,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            for (var i = 0; i < bars.length; i++)
                              Expanded(
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 0.6),
                                  child: AnimatedContainer(
                                    duration:
                                        const Duration(milliseconds: 180),
                                    height: 28 * bars[i] *
                                        (playing
                                            ? (0.55 +
                                                (i % 3 == 0 ? 0.45 : 0.2))
                                            : 1.0),
                                    decoration: BoxDecoration(
                                      color: me
                                          ? Colors.white
                                              .withValues(alpha: 0.92)
                                          : themeCtrl.text
                                              .withValues(alpha: 0.55),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      StreamBuilder<Duration>(
                        stream: playing
                            ? _player.onPositionChanged
                            : const Stream.empty(),
                        builder: (_, snap) {
                          final pos = snap.data ?? Duration.zero;
                          String label = '0:00';
                          if (playing && pos.inMilliseconds > 0) {
                            final s = pos.inSeconds;
                            label =
                                '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
                          }
                          return Text(
                            label,
                            style: TextStyle(
                              fontSize: 11,
                              color: me
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : themeCtrl.muted,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      case 'file':
        final name = m.content.isNotEmpty ? m.content : 'Файл';
        final url = (m.fileUrl ?? '').trim();
        return InkWell(
          onTap: (_selecting || url.isEmpty) ? null : () => _openOrDownloadFile(url, name),
          borderRadius: BorderRadius.circular(12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: me
                      ? Colors.white.withValues(alpha: 0.2)
                      : SLineColors.accentA.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.insert_drive_file_rounded,
                    color: me ? Colors.white : SLineColors.accentA),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: me ? Colors.white : themeCtrl.text)),
                    Text('Нажмите, чтобы скачать',
                        style: TextStyle(
                            fontSize: 11,
                            color: me
                                ? Colors.white70
                                : themeCtrl.muted)),
                  ],
                ),
              ),
            ],
          ),
        );
      case 'circle':
      case 'video':
        final vu = normalizeMediaUrl(m.fileUrl ?? '');
        if (vu.isEmpty) {
          return Text(m.type == 'circle' ? '⭕ Кружок' : '🎬 Видео',
              style: TextStyle(color: me ? Colors.white : themeCtrl.text));
        }
        return GestureDetector(
          onTap: _selecting ? null : () => _openMediaViewer(vu, isVideo: true),
          child: _NetVideo(url: vu, circle: m.type == 'circle'),
        );
      case 'gift':
        final info = m.gift ??
            giftInfoFromMessageFields(
              {
                'type': 'gift',
                'file_url': m.fileUrl,
                'sender_id': m.senderId,
              },
              m.content,
            ) ??
            const GiftInfo(
              giftId: 'legacy',
              emoji: '🎁',
              title: 'Подарок',
              cost: 0,
              collectible: false,
            );
        final isMine = me;
        return GestureDetector(
          onTap: () => _openGiftDetail(m, info, isMine: isMine),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.2, end: 1),
            duration: const Duration(milliseconds: 550),
            curve: Curves.elasticOut,
            builder: (_, t, child) => Transform.scale(scale: t, child: child),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 22, vertical: 16),
                  decoration: BoxDecoration(
                    color: themeCtrl.light
                        ? Colors.white.withValues(alpha: 0.55)
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: info.collectible
                          ? SLineColors.accentA.withValues(alpha: 0.65)
                          : (themeCtrl.light
                              ? Colors.black.withValues(alpha: 0.06)
                              : Colors.white.withValues(alpha: 0.1)),
                    ),
                  ),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(info.emoji,
                        style: const TextStyle(fontSize: 64)),
                    const SizedBox(height: 6),
                    Text(info.title,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: themeCtrl.text)),
                    const SizedBox(height: 2),
                    Text(
                      isMine
                          ? 'Отправлено · ${info.cost} SCoin'
                          : 'Вам подарок · ${info.refund} SCoin',
                      style: TextStyle(
                          fontSize: 11, color: themeCtrl.muted),
                    ),
                  ]),
                ),
              ],
            ),
          ),
        );
      case 'location':
        Map<String, dynamic> loc = {};
        try {
          loc = jsonDecode(m.content) as Map<String, dynamic>;
        } catch (_) {}
        final url = (loc['url'] ?? m.fileUrl ?? '').toString();
        final label = (loc['label'] ?? 'Геопозиция').toString();
        final lat = loc['lat'];
        final lng = loc['lng'];
        return InkWell(
          onTap: () async {
            if (url.isEmpty) return;
            final u = Uri.parse(url);
            if (await canLaunchUrl(u)) {
              await launchUrl(u, mode: LaunchMode.externalApplication);
            }
          },
          child: Container(
            width: 220,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.black12,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.location_on,
                      color: me ? Colors.white : SLineColors.accentA, size: 22),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(label,
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: me ? Colors.white : themeCtrl.text)),
                  ),
                ]),
                if (lat != null && lng != null) ...[
                  const SizedBox(height: 4),
                  Text('$lat, $lng',
                      style: TextStyle(
                          fontSize: 11,
                          color: me ? Colors.white70 : themeCtrl.muted)),
                ],
                const SizedBox(height: 6),
                Text('Открыть в картах',
                    style: TextStyle(
                        fontSize: 12,
                        color: me ? Colors.white70 : SLineColors.accentA)),
              ],
            ),
          ),
        );
      case 'poll':
        Map<String, dynamic> poll = {};
        try {
          poll = jsonDecode(m.content) as Map<String, dynamic>;
        } catch (_) {}
        final q = (poll['q'] ?? '').toString();
        final opts = (poll['opts'] as List?) ?? [];
        var total = 0;
        for (final o in opts) {
          if (o is Map) {
            final v = o['votes'];
            if (v is List) total += v.length;
          }
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(q,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: me ? Colors.white : themeCtrl.text)),
            const SizedBox(height: 8),
            for (var i = 0; i < opts.length; i++)
              if (opts[i] is Map)
                Builder(builder: (_) {
                  final o = Map<String, dynamic>.from(opts[i] as Map);
                  final votes = (o['votes'] is List)
                      ? (o['votes'] as List).map((e) => e.toString()).toList()
                      : <String>[];
                  final pct =
                      total == 0 ? 0.0 : (votes.length / total * 100);
                  final mine = votes.contains(widget.user.uid);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: InkWell(
                      onTap: () => _votePoll(m, i),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 220,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: me
                                  ? Colors.white38
                                  : themeCtrl.line),
                        ),
                        child: Stack(children: [
                          Positioned.fill(
                            child: FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: (pct / 100).clamp(0.0, 1.0),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: me
                                      ? Colors.white24
                                      : SLineColors.accentA
                                          .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                          Row(
                            mainAxisAlignment:
                                MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  '${o['t']}${mine ? ' ✓' : ''}',
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: me
                                          ? Colors.white
                                          : themeCtrl.text),
                                ),
                              ),
                              Text('${pct.round()}%',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: me
                                          ? Colors.white70
                                          : themeCtrl.muted)),
                            ],
                          ),
                        ]),
                      ),
                    ),
                  );
                }),
          ],
        );
      default:
        final plain = sanitizeChatText(m.content).trim();
        // TG emoji games: 🏀 ⚽ 🎯 🎰 🎲
        final game = TgEmojiGame.detect(plain);
        if (game != null) {
          return TgEmojiGame(kind: game, msgId: m.id);
        }
        return Text(plain,
            style: TextStyle(color: me ? Colors.white : themeCtrl.text));
    }
  }
}

/// Мини-игры эмодзи как в Telegram (баскетбол / слоты / кости)
class TgEmojiGame extends StatefulWidget {
  final String kind; // basket | slots | dice
  final String msgId;
  const TgEmojiGame({super.key, required this.kind, required this.msgId});

  static String? detect(String text) {
    final pure = text
        .replaceAll('\uFE0F', '')
        .replaceAll(RegExp(r'\s'), '')
        .trim();
    if (pure == '🏀' || pure == '⚽' || pure == '🎯') return 'basket';
    if (pure == '🎰') return 'slots';
    if (pure == '🎲') return 'dice';
    return null;
  }

  static double _hash(String s) {
    var h = 2166136261;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 16777619) & 0xFFFFFFFF;
    }
    return (h & 0xFFFFFFFF) / 4294967296.0;
  }

  @override
  State<TgEmojiGame> createState() => _TgEmojiGameState();
}

class _TgEmojiGameState extends State<TgEmojiGame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final bool scored;
  late final int diceFace;
  late final List<String> reels;

  @override
  void initState() {
    super.initState();
    final r = TgEmojiGame._hash('${widget.msgId}:${widget.kind}');
    scored = r < 0.38;
    diceFace = 1 + (TgEmojiGame._hash('${widget.msgId}:dice') * 6).floor() % 6;
    const sym = ['7', '🍋', '🍒', '🍇', '🔔', '⭐', '🍌'];
    reels = [
      sym[(TgEmojiGame._hash('${widget.msgId}:a') * sym.length).floor() %
          sym.length],
      sym[(TgEmojiGame._hash('${widget.msgId}:b') * sym.length).floor() %
          sym.length],
      sym[(TgEmojiGame._hash('${widget.msgId}:c') * sym.length).floor() %
          sym.length],
    ];
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200))
      ..forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.kind == 'slots') return _slots();
    if (widget.kind == 'dice') return _dice();
    return _basket();
  }

  Widget _basket() {
    return SizedBox(
      width: 140,
      height: 168,
      child: ClipRect(
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) {
          final t = Curves.easeOutCubic.transform(_c.value);
          // ball path
          double bx, by, scale;
          if (scored) {
            // up into hoop then down through net
            if (t < 0.45) {
              final u = t / 0.45;
              bx = 0;
              by = -90 * Curves.easeOut.transform(u);
              scale = 1.0 - 0.15 * u;
            } else if (t < 0.7) {
              final u = (t - 0.45) / 0.25;
              bx = 0;
              by = -90 + 40 * u;
              scale = 0.85 - 0.25 * u;
            } else {
              final u = (t - 0.7) / 0.3;
              bx = 0;
              by = -50 + 58 * u;
              scale = 0.55;
            }
          } else {
            // miss to the side
            final u = t;
            bx = 48 * Curves.easeIn.transform(u);
            by = -85 * math.sin(u * math.pi) + 10 * u;
            scale = 1.0 - 0.1 * u;
          }
          return Stack(
            alignment: Alignment.center,
            children: [
              // backboard + rim
              Positioned(
                top: 8,
                child: Column(
                  children: [
                    Container(
                      width: 70,
                      height: 48,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF5F5F5),
                        border: Border.all(
                            color: const Color(0xFFE74C3C), width: 3),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    Transform.translate(
                      offset: const Offset(0, -6),
                      child: Container(
                        width: 56,
                        height: 10,
                        decoration: BoxDecoration(
                          border: Border.all(
                              color: const Color(0xFFE74C3C), width: 4),
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                    ),
                    // net
                    CustomPaint(
                      size: const Size(48, 36),
                      painter: _NetPainter(),
                    ),
                  ],
                ),
              ),
              // ball
              Positioned(
                bottom: 18,
                child: Transform.translate(
                  offset: Offset(bx, by),
                  child: Transform.scale(
                    scale: scale,
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          center: Alignment(-0.3, -0.3),
                          colors: [Color(0xFFFF9A3C), Color(0xFFD35400)],
                        ),
                        boxShadow: [
                          BoxShadow(
                              color: Colors.black38,
                              blurRadius: 8,
                              offset: Offset(0, 3)),
                        ],
                      ),
                      child: CustomPaint(painter: _BallLinesPainter()),
                    ),
                  ),
                ),
              ),
              if (scored && t > 0.55)
                ...List.generate(8, (i) {
                  final a = i * math.pi / 4;
                  final d = 30 + 40 * ((t - 0.55) / 0.45);
                  return Positioned(
                    left: 70 + math.cos(a) * d,
                    top: 50 + math.sin(a) * d,
                    child: Opacity(
                      opacity: (1 - ((t - 0.55) / 0.45)).clamp(0.0, 1.0),
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: [
                            Colors.yellow,
                            Colors.pink,
                            Colors.lightGreen,
                            Colors.cyan
                          ][i % 4],
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  );
                }),
            ],
          );
        },
      ),
      ), // ClipRect
    );
  }

  Widget _slots() {
    // width 160 + padding давали OVERFLOWED BY ~8px — делаем шире и без лишних отступов
    return Container(
      width: 176,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFF5F5F5), Color(0xFFD0D0D0)],
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(color: Colors.black38, blurRadius: 12, offset: Offset(0, 4))
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          return AnimatedBuilder(
            animation: _c,
            builder: (_, __) {
              final delay = i * 0.15;
              final local =
                  ((_c.value - delay) / (1 - delay)).clamp(0.0, 1.0);
              final blur = (1 - Curves.easeOut.transform(local)) * 2;
              return Container(
                width: 42,
                height: 52,
                margin: EdgeInsets.only(left: i == 0 ? 0 : 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1A1A),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Opacity(
                  opacity: 0.4 + 0.6 * local,
                  child: Text(
                    reels[i],
                    style: TextStyle(
                      fontSize: 24,
                      color: Colors.white,
                      shadows: blur > 0.2
                          ? [Shadow(color: Colors.white24, blurRadius: blur * 4)]
                          : null,
                    ),
                  ),
                ),
              );
            },
          );
        }),
      ),
    );
  }

  Widget _dice() {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        final rot = _c.value * math.pi * 2;
        final scale = 0.5 + 0.5 * Curves.elasticOut.transform(_c.value);
        return Transform.rotate(
          angle: rot,
          child: Transform.scale(
            scale: scale,
            child: Container(
              width: 64,
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [
                  BoxShadow(
                      color: Colors.black38,
                      blurRadius: 10,
                      offset: Offset(0, 4))
                ],
              ),
              child: Text('$diceFace',
                  style: const TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF222222))),
            ),
          ),
        );
      },
    );
  }
}

class _NetPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white54
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < 6; i++) {
      final x = size.width * (i / 5);
      canvas.drawLine(Offset(x * 0.85 + size.width * 0.075, 0),
          Offset(x, size.height), p);
    }
    for (var j = 1; j < 4; j++) {
      final y = size.height * (j / 4);
      canvas.drawLine(Offset(size.width * 0.08, y),
          Offset(size.width * 0.92, y), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _BallLinesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0xFF2C1810).withValues(alpha: 0.55)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final c = Offset(size.width / 2, size.height / 2);
    canvas.drawLine(
        Offset(c.dx, 4), Offset(c.dx, size.height - 4), p);
    canvas.drawLine(
        Offset(4, c.dy), Offset(size.width - 4, c.dy), p);
    canvas.drawArc(
        Rect.fromCenter(center: c, width: size.width * 0.7, height: size.height),
        -0.8,
        1.6,
        false,
        p);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _SwipeReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  final VoidCallback? onSwipeBack;
  const _SwipeReply({
    required this.child,
    required this.onReply,
    this.onSwipeBack,
  });
  @override
  State<_SwipeReply> createState() => _SwipeReplyState();
}

class _SwipeReplyState extends State<_SwipeReply> {
  double dx = 0;
  @override
  Widget build(BuildContext context) {
    // Только свайп влево = ответ. Выход из чата — свайп всего экрана.
    return GestureDetector(
      onHorizontalDragUpdate: (d) {
        // только влево (ответ)
        if (d.delta.dx > 0 && dx >= 0) return;
        setState(() => dx = (dx + d.delta.dx).clamp(-72.0, 0.0));
      },
      onHorizontalDragEnd: (_) {
        if (dx < -36) {
          widget.onReply();
        }
        setState(() => dx = 0);
      },
      child: Transform.translate(offset: Offset(dx, 0), child: widget.child),
    );
  }
}

// ── stories stub ────────────────────────────────────────────

/// GIF picker (Tenor) — как на веб-версии
class _GifPickerSheet extends StatefulWidget {
  final ValueChanged<String> onPick;
  const _GifPickerSheet({required this.onPick});
  @override
  State<_GifPickerSheet> createState() => _GifPickerSheetState();
}

class _GifPickerSheetState extends State<_GifPickerSheet> {
  final qCtrl = TextEditingController();
  List<String> urls = [];
  bool loading = true;
  Timer? _debounce;

  static const cats = <(String, String)>[
    ('', 'Тренды'),
    ('funny', 'Смешное'),
    ('love', 'Любовь'),
    ('reaction', 'Реакции'),
    ('wow', 'Вау'),
    ('sad', 'Грусть'),
  ];
  String cat = '';

  @override
  void initState() {
    super.initState();
    _load('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    qCtrl.dispose();
    super.dispose();
  }

  Future<void> _load(String q) async {
    setState(() => loading = true);
    final list = await TenorGif.search(q);
    if (mounted) {
      setState(() {
        urls = list;
        loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height * 0.55;
    return SizedBox(
      height: h,
      child: Column(children: [
        const SizedBox(height: 8),
        Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
              color: themeCtrl.muted.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(2)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: qCtrl,
                decoration: InputDecoration(
                  hintText: 'Поиск GIF',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  filled: true,
                  fillColor: themeCtrl.input,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                onChanged: (v) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 350), () {
                    _load(v.trim());
                  });
                },
              ),
            ),
            IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context)),
          ]),
        ),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            children: [
              for (final c in cats)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(c.$2, style: const TextStyle(fontSize: 12)),
                    selected: cat == c.$1,
                    selectedColor: SLineColors.accentA,
                    labelStyle: TextStyle(
                        color: cat == c.$1 ? Colors.white : themeCtrl.muted),
                    onSelected: (_) {
                      setState(() => cat = c.$1);
                      qCtrl.text = c.$1;
                      _load(c.$1);
                    },
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : urls.isEmpty
                  ? Center(
                      child: Text('Ничего не найдено',
                          style: TextStyle(color: themeCtrl.muted)))
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 6,
                        mainAxisSpacing: 6,
                      ),
                      itemCount: urls.length,
                      itemBuilder: (_, i) {
                        final u = urls[i];
                        return InkWell(
                          onTap: () => widget.onPick(u),
                          borderRadius: BorderRadius.circular(14),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.network(
                              u,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                  color: themeCtrl.input,
                                  child: const Icon(Icons.broken_image)),
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}

class _NetVideo extends StatefulWidget {
  final String url;
  final bool circle;
  const _NetVideo({required this.url, this.circle = false});
  @override
  State<_NetVideo> createState() => _NetVideoState();
}

class _NetVideoState extends State<_NetVideo> {
  VideoPlayerController? c;
  String? _err;
  /// Кружок: true = чуть больше на месте + звук (как TG, не fullscreen)
  bool _circleExpanded = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    var u = widget.url.trim();
    if (u.isEmpty) {
      if (mounted) setState(() => _err = 'empty');
      return;
    }
    // B2 private → signed URL
    try {
      if (B2Storage.isB2Url(u)) {
        u = await B2Storage.resolveDownloadUrl(u);
      }
    } catch (_) {}
    Object? lastErr;
    // Несколько стратегий: local → download file → networkUrl → network без headers
    final strategies = <Future<VideoPlayerController> Function()>[
      () async {
        if (u.startsWith('data:')) {
          final comma = u.indexOf(',');
          if (comma < 0) throw Exception('bad data uri');
          final bytes = base64Decode(u.substring(comma + 1));
          final dir = await getTemporaryDirectory();
          final f = File(
              '${dir.path}/vid_${DateTime.now().millisecondsSinceEpoch}.mp4');
          await f.writeAsBytes(bytes, flush: true);
          final ctrl = VideoPlayerController.file(f);
          await ctrl.initialize();
          return ctrl;
        }
        if (!u.startsWith('http://') && !u.startsWith('https://')) {
          final f = File(u);
          if (!await f.exists()) throw Exception('local missing');
          final ctrl = VideoPlayerController.file(f);
          await ctrl.initialize();
          return ctrl;
        }
        throw Exception('skip');
      },
      () async {
        final f = await downloadMediaToTemp(u, extHint: 'mp4');
        final ctrl = VideoPlayerController.file(f);
        await ctrl.initialize();
        return ctrl;
      },
      () async {
        final ctrl = VideoPlayerController.networkUrl(Uri.parse(u));
        await ctrl.initialize();
        return ctrl;
      },
      () async {
        final ctrl = VideoPlayerController.networkUrl(
          Uri.parse(u),
          httpHeaders: kMediaHeaders,
        );
        await ctrl.initialize();
        return ctrl;
      },
    ];
    for (final s in strategies) {
      try {
        final ctrl = await s();
        await ctrl.setLooping(widget.circle);
        // В ленте кружок без звука (как TG); звук — при открытии
        await ctrl.setVolume(widget.circle ? 0 : 1);
        if (widget.circle) await ctrl.play();
        if (!mounted) {
          await ctrl.dispose();
          return;
        }
        setState(() {
          c = ctrl;
          _err = null;
        });
        return;
      } catch (e) {
        lastErr = e;
      }
    }
    if (mounted) setState(() => _err = '$lastErr');
  }

  @override
  void dispose() {
    c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_err != null) {
      return GestureDetector(
        onTap: () {
          setState(() {
            _err = null;
            c?.dispose();
            c = null;
          });
          _init();
        },
        child: SizedBox(
          width: widget.circle ? 150 : 220,
          height: widget.circle ? 150 : 120,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.replay, size: 28, color: themeCtrl.muted),
                const SizedBox(height: 6),
                Text('Нажмите, чтобы повторить',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: themeCtrl.muted, fontSize: 11)),
              ],
            ),
          ),
        ),
      );
    }
    final ok = c != null && c!.value.isInitialized;
    if (widget.circle) {
      // Как в TG: на месте, чуть больше при тапе, со звуком; без fullscreen
      final size = _circleExpanded ? 220.0 : 120.0;
      final ringW = _circleExpanded ? 3.5 : 2.0;
      return GestureDetector(
        onTap: () async {
          if (!ok) return;
          final next = !_circleExpanded;
          setState(() => _circleExpanded = next);
          try {
            if (next) {
              await c!.setVolume(1);
              await c!.seekTo(Duration.zero);
              await c!.play();
            } else {
              await c!.setVolume(0);
              if (!c!.value.isPlaying) await c!.play();
            }
          } catch (_) {}
          if (mounted) setState(() {});
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              ClipOval(
                child: SizedBox(
                  width: size,
                  height: size,
                  child: ok
                      ? FittedBox(
                          fit: BoxFit.cover,
                          child: SizedBox(
                            width: c!.value.size.width,
                            height: c!.value.size.height,
                            child: VideoPlayer(c!),
                          ),
                        )
                      : const Center(
                          child:
                              CircularProgressIndicator(strokeWidth: 2)),
                ),
              ),
              if (ok)
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: c!,
                      builder: (_, __) {
                        final v = c!.value;
                        final t = v.duration.inMilliseconds == 0
                            ? 0.0
                            : v.position.inMilliseconds /
                                v.duration.inMilliseconds;
                        return CustomPaint(
                          painter: _CircleProgressPainter(
                            progress: t.clamp(0.0, 1.0),
                            color: Colors.white.withValues(alpha: 0.9),
                            strokeWidth: ringW,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              if (_circleExpanded && ok)
                Positioned(
                  bottom: 8,
                  child: Icon(
                    c!.value.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
                    color: Colors.white.withValues(alpha: 0.9),
                    size: 28,
                  ),
                ),
            ],
          ),
        ),
      );
    }
    final child = ok
        ? AspectRatio(
            aspectRatio:
                c!.value.aspectRatio == 0 ? 1 : c!.value.aspectRatio,
            child: VideoPlayer(c!))
        : const SizedBox(
            width: 220,
            height: 120,
            child: Center(
                child: CircularProgressIndicator(strokeWidth: 2)));
    return GestureDetector(
      onTap: () {
        if (!ok) return;
        c!.value.isPlaying ? c!.pause() : c!.play();
        setState(() {});
      },
      child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(width: 220, child: child)),
    );
  }

  Future<void> _openCircleViewer() async {
    if (c == null || !c!.value.isInitialized) return;
    await c!.pause();
    if (!mounted) return;
    // Как в TG: чуть больше с места, не на весь экран
    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'circle',
      barrierColor: Colors.black.withValues(alpha: 0.45),
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (ctx, a1, a2) {
        return _CircleViewerDialog(url: widget.url);
      },
      transitionBuilder: (ctx, anim, _, child) {
        final curved =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.42, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
    if (mounted && c != null) {
      try {
        await c!.setVolume(0);
        await c!.play();
      } catch (_) {}
      setState(() {});
    }
  }
}



/// Плеер аудио-файла (как Spotify-лайт): обложка-нота, seek, play/pause
class _AudioFilePlayerSheet extends StatefulWidget {
  final String url;
  final String title;
  const _AudioFilePlayerSheet({required this.url, required this.title});
  @override
  State<_AudioFilePlayerSheet> createState() => _AudioFilePlayerSheetState();
}

class _AudioFilePlayerSheetState extends State<_AudioFilePlayerSheet> {
  final AudioPlayer _p = AudioPlayer();
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _playing = false;
  bool _ready = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      _p.onPositionChanged.listen((d) {
        if (mounted) setState(() => _pos = d);
      });
      _p.onDurationChanged.listen((d) {
        if (mounted) setState(() => _dur = d);
      });
      _p.onPlayerComplete.listen((_) {
        if (mounted) setState(() {
          _playing = false;
          _pos = Duration.zero;
        });
      });
      final u = widget.url.trim();
      if (u.startsWith('http')) {
        try {
          final f = await downloadMediaToTemp(u, extHint: 'm4a');
          await _p.play(DeviceFileSource(f.path));
        } catch (_) {
          await _p.play(UrlSource(u));
        }
      } else if (u.startsWith('data:')) {
        final comma = u.indexOf(',');
        final bytes = base64Decode(u.substring(comma + 1));
        final dir = await getTemporaryDirectory();
        final f = File(
            '${dir.path}/aud_${DateTime.now().millisecondsSinceEpoch}.m4a');
        await f.writeAsBytes(bytes, flush: true);
        await _p.play(DeviceFileSource(f.path));
      } else {
        await _p.play(DeviceFileSource(u));
      }
      if (mounted) {
        setState(() {
          _ready = true;
          _playing = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    }
  }

  @override
  void dispose() {
    _p.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final maxMs = _dur.inMilliseconds <= 0 ? 1.0 : _dur.inMilliseconds.toDouble();
    final posMs = _pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      decoration: BoxDecoration(
        color: themeCtrl.panel,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: themeCtrl.muted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF4C7CF3), Color(0xFF6D5DF6)],
                ),
              ),
              child: const Icon(Icons.music_note_rounded,
                  size: 56, color: Colors.white),
            ),
            const SizedBox(height: 16),
            Text(
              widget.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: themeCtrl.text,
              ),
            ),
            const SizedBox(height: 4),
            Text('Аудиофайл',
                style: TextStyle(fontSize: 13, color: themeCtrl.muted)),
            if (_err != null) ...[
              const SizedBox(height: 10),
              Text(_err!,
                  style: const TextStyle(color: Color(0xFFE53955), fontSize: 12)),
            ],
            const SizedBox(height: 18),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: SLineColors.accentA,
                inactiveTrackColor: themeCtrl.muted.withValues(alpha: 0.25),
                thumbColor: SLineColors.accentA,
              ),
              child: Slider(
                value: posMs,
                max: maxMs,
                onChanged: (v) {
                  setState(() => _pos = Duration(milliseconds: v.round()));
                },
                onChangeEnd: (v) async {
                  await _p.seek(Duration(milliseconds: v.round()));
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_fmt(_pos),
                      style: TextStyle(fontSize: 12, color: themeCtrl.muted)),
                  Text(_fmt(_dur),
                      style: TextStyle(fontSize: 12, color: themeCtrl.muted)),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  iconSize: 32,
                  onPressed: () async {
                    final next = _pos - const Duration(seconds: 10);
                    await _p.seek(next < Duration.zero ? Duration.zero : next);
                  },
                  icon: Icon(Icons.replay_10, color: themeCtrl.text),
                ),
                const SizedBox(width: 8),
                Material(
                  color: SLineColors.accentA,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: !_ready
                        ? null
                        : () async {
                            if (_playing) {
                              await _p.pause();
                              setState(() => _playing = false);
                            } else {
                              await _p.resume();
                              setState(() => _playing = true);
                            }
                          },
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Icon(
                        _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 36,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  iconSize: 32,
                  onPressed: () async {
                    final next = _pos + const Duration(seconds: 10);
                    final cap = _dur > Duration.zero ? _dur : next;
                    await _p.seek(next > cap ? cap : next);
                  },
                  icon: Icon(Icons.forward_10, color: themeCtrl.text),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Скачать',
                  iconSize: 28,
                  onPressed: () async {
                    try {
                      final u = widget.url.trim();
                      final name = widget.title.isNotEmpty
                          ? widget.title
                          : 'audio.mp3';
                      final ext = name.contains('.')
                          ? name.split('.').last
                          : 'mp3';
                      final f = await downloadMediaToTemp(u, extHint: ext);
                      Directory dir;
                      try {
                        dir = await getApplicationDocumentsDirectory();
                      } catch (_) {
                        dir = await getTemporaryDirectory();
                      }
                      final safe = name.replaceAll(RegExp(r'[^\w\.\-а-яА-ЯёЁ]+'), '_');
                      final out = File('${dir.path}/$safe');
                      await f.copy(out.path);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Сохранено: ${out.path}'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Не удалось скачать: $e')),
                        );
                      }
                    }
                  },
                  icon: Icon(Icons.download_rounded, color: themeCtrl.text),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleProgressPainter extends CustomPainter {
  final double progress;
  final Color color;
  final double strokeWidth;
  _CircleProgressPainter({
    required this.progress,
    required this.color,
    this.strokeWidth = 3.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = strokeWidth;
    final rect = Offset(stroke / 2, stroke / 2) &
        Size(size.width - stroke, size.height - stroke);
    final bg = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    final fg = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, -1.5708, 6.2832, false, bg);
    canvas.drawArc(rect, -1.5708, 6.2832 * progress, false, fg);
  }

  @override
  bool shouldRepaint(covariant _CircleProgressPainter old) =>
      old.progress != progress;
}

/// Полноэкранный просмотр кружка со звуком и прогрессом (как TG)
class _CircleViewerDialog extends StatefulWidget {
  final String url;
  const _CircleViewerDialog({required this.url});
  @override
  State<_CircleViewerDialog> createState() => _CircleViewerDialogState();
}

class _CircleViewerDialogState extends State<_CircleViewerDialog> {
  VideoPlayerController? c;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final u = widget.url.trim();
    VideoPlayerController? ctrl;
    try {
      if (!u.startsWith('http')) {
        ctrl = VideoPlayerController.file(File(u));
      } else {
        try {
          final f = await downloadMediaToTemp(u, extHint: 'mp4');
          ctrl = VideoPlayerController.file(f);
        } catch (_) {
          ctrl = VideoPlayerController.networkUrl(Uri.parse(u));
        }
      }
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setVolume(1);
      await ctrl.play();
      if (mounted) setState(() => c = ctrl);
    } catch (_) {
      await ctrl?.dispose();
    }
  }

  @override
  void dispose() {
    c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Чуть больше миниатюры (120), не full-screen
    final size = (MediaQuery.of(context).size.shortestSide * 0.62)
        .clamp(200.0, 300.0);
    final ok = c != null && c!.value.isInitialized;
    return Material(
      color: Colors.transparent,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: size,
              height: size,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  ClipOval(
                    child: Container(
                      width: size,
                      height: size,
                      color: Colors.black,
                      child: ok
                          ? FittedBox(
                              fit: BoxFit.cover,
                              child: SizedBox(
                                width: c!.value.size.width,
                                height: c!.value.size.height,
                                child: VideoPlayer(c!),
                              ),
                            )
                          : const Center(
                              child: CircularProgressIndicator(
                                  color: Colors.white)),
                    ),
                  ),
                  if (ok)
                    Positioned.fill(
                      child: AnimatedBuilder(
                        animation: c!,
                        builder: (_, __) {
                          final v = c!.value;
                          final t = v.duration.inMilliseconds == 0
                              ? 0.0
                              : v.position.inMilliseconds /
                                  v.duration.inMilliseconds;
                          return CustomPaint(
                            painter: _CircleProgressPainter(
                              progress: t.clamp(0.0, 1.0),
                              color: Colors.white,
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close, color: Colors.white, size: 28),
            ),
          ],
        ),
      ),
    );
  }
}

/// Полноэкранный просмотр фото/GIF/видео с зумом
class _MediaViewerPage extends StatefulWidget {
  final String url;
  final bool isVideo;
  const _MediaViewerPage({required this.url, required this.isVideo});
  @override
  State<_MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends State<_MediaViewerPage> {
  VideoPlayerController? _vc;
  final _transform = TransformationController();

  @override
  void initState() {
    super.initState();
    if (widget.isVideo) {
      _vc = VideoPlayerController.networkUrl(Uri.parse(widget.url))
        ..initialize().then((_) {
          if (mounted) {
            setState(() {});
            _vc?.play();
          }
        });
    }
  }

  @override
  void dispose() {
    _vc?.dispose();
    _transform.dispose();
    super.dispose();
  }

  Widget _image() {
    final u = widget.url;
    if (u.startsWith('data:image')) {
      try {
        final comma = u.indexOf(',');
        final bytes = base64Decode(u.substring(comma + 1));
        return Image.memory(bytes, fit: BoxFit.contain);
      } catch (_) {
        return const Text('Не удалось открыть',
            style: TextStyle(color: Colors.white54));
      }
    }
    return Image.network(
      u,
      fit: BoxFit.contain,
      loadingBuilder: (_, child, p) {
        if (p == null) return child;
        return const Center(
            child: CircularProgressIndicator(color: Colors.white54));
      },
      errorBuilder: (_, __, ___) => const Text('Не загрузилось',
          style: TextStyle(color: Colors.white54)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(children: [
          Center(
            child: widget.isVideo
                ? (_vc != null && _vc!.value.isInitialized
                    ? GestureDetector(
                        onTap: () {
                          _vc!.value.isPlaying
                              ? _vc!.pause()
                              : _vc!.play();
                          setState(() {});
                        },
                        child: InteractiveViewer(
                          minScale: 0.5,
                          maxScale: 4,
                          child: AspectRatio(
                            aspectRatio: _vc!.value.aspectRatio == 0
                                ? 16 / 9
                                : _vc!.value.aspectRatio,
                            child: VideoPlayer(_vc!),
                          ),
                        ),
                      )
                    : const CircularProgressIndicator(color: Colors.white54))
                : InteractiveViewer(
                    transformationController: _transform,
                    minScale: 0.5,
                    maxScale: 5,
                    child: _image(),
                  ),
          ),
          Positioned(
            top: 4,
            left: 4,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => Navigator.pop(context),
            ),
          ),
          if (widget.isVideo && _vc != null && _vc!.value.isInitialized)
            Positioned(
              bottom: 24,
              left: 0,
              right: 0,
              child: IconButton(
                icon: Icon(
                  _vc!.value.isPlaying
                      ? Icons.pause_circle_filled
                      : Icons.play_circle_filled,
                  color: Colors.white,
                  size: 48,
                ),
                onPressed: () {
                  _vc!.value.isPlaying ? _vc!.pause() : _vc!.play();
                  setState(() {});
                },
              ),
            ),
        ]),
      ),
    );
  }
}

/// Запись кружка как в Telegram: зажал → вверх = замок, влево = отмена
class _InAppCircleRecorder extends StatefulWidget {
  const _InAppCircleRecorder();
  @override
  State<_InAppCircleRecorder> createState() => _InAppCircleRecorderState();
}

class _InAppCircleRecorderState extends State<_InAppCircleRecorder>
    with SingleTickerProviderStateMixin {
  CameraController? _cam;
  bool _ready = false;
  bool _recording = false;
  bool _locked = false;
  bool _cancelZone = false;
  String? _error;
  DateTime? _started;
  int _ms = 0;
  Timer? _tick;
  Offset _drag = Offset.zero;
  int _camIndex = 0;
  List<CameraDescription> _cams = [];
  late final AnimationController _pulse;
  // Непрерывный жест без отпускания (как голосовое)
  int? _activePointer;
  Offset _pointerOrigin = Offset.zero;
  bool _holding = false;
  Offset _pendingDrag = Offset.zero; // накопленный свайп до старта записи

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _init();
  }

  Future<void> _init() async {
    try {
      final cam = await Permission.camera.request();
      final mic = await Permission.microphone.request();
      if (!cam.isGranted || !mic.isGranted) {
        setState(() => _error = 'Нужен доступ к камере и микрофону');
        return;
      }
      _cams = await availableCameras();
      if (_cams.isEmpty) {
        setState(() => _error = 'Камера не найдена');
        return;
      }
      // Фронт приоритетнее
      final front = _cams.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.front);
      if (front >= 0) _camIndex = front;
      await _openCam(_camIndex);
      // Как голосовое: сразу начинаем запись (пользователь уже зажал)
      if (mounted && _ready) await _startRec();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _openCam(int idx) async {
    try {
      final old = _cam;
      _cam = null;
      await old?.dispose();
      final c = CameraController(
        _cams[idx],
        ResolutionPreset.medium,
        enableAudio: true,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _cam = c;
        _ready = true;
        _camIndex = idx;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Камера: $e');
    }
  }

  Future<void> _flip() async {
    if (_cams.length < 2 || _recording) return;
    final next = (_camIndex + 1) % _cams.length;
    await _openCam(next);
  }

  Future<void> _startRec() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized || _recording) return;
    try {
      // Оптимистично помечаем запись — жесты работают сразу, без ожидания
      setState(() {
        _recording = true;
        _locked = false;
        _cancelZone = false;
        _drag = _pendingDrag;
      });
      await c.startVideoRecording();
      _tick?.cancel();
      _started = DateTime.now();
      _ms = 0;
      _tick = Timer.periodic(const Duration(milliseconds: 50), (_) {
        if (!mounted || !_recording) return;
        setState(() {
          _ms = DateTime.now().difference(_started!).inMilliseconds;
        });
      });
      // Если палец уже уехал вверх/влево до готовности камеры — применить
      if (mounted) _applyDrag(_pendingDrag);
      HapticFeedback.mediumImpact();
      Future.delayed(const Duration(seconds: 60), () async {
        if (_recording && mounted && !_locked) await _finish(send: true);
      });
    } catch (e) {
      if (mounted) {
        setState(() => _recording = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Запись: $e')));
      }
    }
  }

  void _applyDrag(Offset o) {
    if (_locked) return;
    // Пороги как в TG: небольшой свайп уже срабатывает
    final cancel = o.dx < -40;
    final lock = o.dy < -40 && !cancel;
    if (!mounted) return;
    setState(() {
      _drag = o;
      _pendingDrag = o;
      _cancelZone = cancel;
      if (lock) {
        _locked = true;
        _cancelZone = false;
        _activePointer = null;
        _holding = false;
        HapticFeedback.mediumImpact();
      }
    });
  }

  void _onPointerDown(PointerDownEvent e) {
    if (_locked) return;
    if (_activePointer != null && _activePointer != e.pointer) return;
    _activePointer = e.pointer;
    _pointerOrigin = e.position;
    _holding = true;
    _pendingDrag = Offset.zero;
    _drag = Offset.zero;
    _cancelZone = false;
    HapticFeedback.mediumImpact();
    if (!_recording && _ready) {
      _startRec();
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_locked) return;
    if (_activePointer != e.pointer) return;
    final o = e.position - _pointerOrigin;
    _pendingDrag = o;
    if (_recording || _holding) {
      _applyDrag(o);
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    if (_activePointer != null && _activePointer != e.pointer) return;
    _activePointer = null;
    _holding = false;
    if (!_recording) return;
    if (_locked) return; // ждём кнопки Отправить / Отмена
    if (_cancelZone) {
      _finish(send: false);
    } else {
      _finish(send: true);
    }
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (_activePointer != e.pointer) return;
    _activePointer = null;
    _holding = false;
  }

  Future<void> _finish({required bool send}) async {
    final c = _cam;
    if (!_recording || c == null) {
      if (mounted) Navigator.pop(context);
      return;
    }
    _tick?.cancel();
    _tick = null;
    try {
      final file = await c.stopVideoRecording();
      setState(() {
        _recording = false;
        _locked = false;
        _cancelZone = false;
      });
      if (!send) {
        try {
          await File(file.path).delete();
        } catch (_) {}
        if (mounted) Navigator.pop(context);
        return;
      }
      var path = file.path;
      if (!path.toLowerCase().endsWith('.mp4')) {
        final dir = await getTemporaryDirectory();
        final out = File(
            '${dir.path}/circle_${DateTime.now().millisecondsSinceEpoch}.mp4');
        await File(path).copy(out.path);
        path = out.path;
      }
      // слишком короткие — отмена
      if (_ms < 400) {
        try {
          await File(path).delete();
        } catch (_) {}
        if (mounted) Navigator.pop(context);
        return;
      }
      if (mounted) Navigator.pop(context, path);
    } catch (e) {
      if (mounted) {
        setState(() => _recording = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Кружок: ${slErrorText(e)}')));
        Navigator.pop(context);
      }
    }
  }

  String get _timeLabel {
    final s = _ms ~/ 1000;
    final frac = (_ms % 1000) ~/ 100;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')},$frac';
  }

  @override
  void dispose() {
    _tick?.cancel();
    _pulse.dispose();
    _cam?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_ms / 60000).clamp(0.0, 1.0);
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0C),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Камера не перехватывает жесты
          if (_ready && _cam != null)
            Positioned.fill(
              child: IgnorePointer(
                child: Opacity(
                  opacity: 0.25,
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: _cam!.value.previewSize?.height ?? 400,
                      height: _cam!.value.previewSize?.width ?? 400,
                      child: CameraPreview(_cam!),
                    ),
                  ),
                ),
              ),
            ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      Colors.black.withValues(alpha: 0.15),
                      Colors.black.withValues(alpha: 0.85),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 16)),
              ),
            )
          else if (!_ready || _cam == null)
            const Center(
                child: CircularProgressIndicator(color: Colors.white54))
          else
            Center(
              child: IgnorePointer(
                child: SizedBox(
                  width: MediaQuery.of(context).size.width * 0.82,
                  height: MediaQuery.of(context).size.width * 0.82,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (_recording)
                        SizedBox.expand(
                          child: CustomPaint(
                            painter: _CircleProgressPainter(
                              progress: progress,
                              color: _cancelZone
                                  ? const Color(0xFFFF3B30)
                                  : const Color(0xFF3390EC),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(6),
                        child: ClipOval(
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: FittedBox(
                              fit: BoxFit.cover,
                              child: SizedBox(
                                width: _cam!.value.previewSize?.height ?? 300,
                                height: _cam!.value.previewSize?.width ?? 300,
                                child: CameraPreview(_cam!),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // Полноэкранный слой жестов ПОВЕРХ камеры
          // зажал → вверх = замок, влево = отмена, отпустил = отправить
          if (!_locked)
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onPointerDown,
                onPointerMove: _onPointerMove,
                onPointerUp: _onPointerUp,
                onPointerCancel: _onPointerCancel,
                child: const ColoredBox(color: Color(0x01000000)),
              ),
            ),
          // Таймер + Отмена (кликабельная когда locked)
          if (_recording)
            Positioned(
              left: 0,
              right: 0,
              bottom: 110 + bottomPad,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedBuilder(
                    animation: _pulse,
                    builder: (_, __) => Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color.lerp(
                          const Color(0xFFFF3B30),
                          const Color(0xFFFF3B30).withValues(alpha: 0.4),
                          _pulse.value,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_locked)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _finish(send: false),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _timeLabel,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.9),
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 14),
                            const Text(
                              'Отмена',
                              style: TextStyle(
                                color: Color(0xFFFF3B30),
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Text(
                      _cancelZone
                          ? 'Отпустите, чтобы отменить'
                          : '$_timeLabel  ← Влево — отмена',
                      style: TextStyle(
                        color: _cancelZone
                            ? const Color(0xFFFF3B30)
                            : Colors.white.withValues(alpha: 0.9),
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                ],
              ),
            ),
          // Замок (свайп вверх)
          if (_recording && !_locked)
            Positioned(
              right: 28,
              bottom: 180 + bottomPad,
              child: IgnorePointer(
                child: Opacity(
                  opacity: (_drag.dy < -15 ? 1.0 : 0.45)
                      .clamp(0.35, 1.0)
                      .toDouble(),
                  child: Column(
                    children: [
                      Icon(Icons.lock_outline_rounded,
                          color: Colors.white.withValues(alpha: 0.85),
                          size: 26),
                      Icon(Icons.keyboard_arrow_up_rounded,
                          color: Colors.white.withValues(alpha: 0.55),
                          size: 22),
                    ],
                  ),
                ),
              ),
            ),
          if (_recording && _locked)
            Positioned(
              right: 36,
              bottom: 190 + bottomPad,
              child: Icon(Icons.pause_rounded,
                  color: Colors.white.withValues(alpha: 0.7), size: 28),
            ),
          // Левые кнопки
          if (!_recording)
            Positioned(
              left: 20,
              bottom: 28 + bottomPad,
              child: Row(
                children: [
                  _CircleSideBtn(
                    icon: Icons.cameraswitch_rounded,
                    onTap: _flip,
                  ),
                  const SizedBox(width: 12),
                  _CircleSideBtn(
                    icon: Icons.flash_off_rounded,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          // Кнопка: locked → отправить; cancel zone → иконка удаления
          Positioned(
            right: 20,
            bottom: 20 + bottomPad,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (!_recording) {
                  if (_ready) _startRec();
                  return;
                }
                if (_locked) {
                  _finish(send: true);
                }
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _cancelZone
                      ? const Color(0xFFFF3B30)
                      : const Color(0xFF3390EC),
                  boxShadow: [
                    BoxShadow(
                      color: (_cancelZone
                              ? const Color(0xFFFF3B30)
                              : const Color(0xFF3390EC))
                          .withValues(alpha: 0.45),
                      blurRadius: 18,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: Icon(
                  _cancelZone
                      ? Icons.delete_outline_rounded
                      : _locked
                          ? Icons.send_rounded
                          : Icons.radio_button_checked,
                  color: Colors.white,
                  size: 32,
                ),
              ),
            ),
          ),
          // Отдельная кнопка «Отмена» снизу когда locked (надёжно)
          if (_recording && _locked)
            Positioned(
              left: 20,
              bottom: 28 + bottomPad,
              child: TextButton(
                onPressed: () => _finish(send: false),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFFF3B30),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                child: const Text(
                  'Отмена',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          // Закрыть (если ещё не пишем)
          if (!_recording)
            Positioned(
              top: MediaQuery.of(context).padding.top + 8,
              left: 8,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white70),
                onPressed: () => Navigator.pop(context),
              ),
            ),
        ],
      ),
    );
  }
}

class _CircleSideBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  const _CircleSideBtn({required this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.12),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, color: Colors.white70, size: 22),
        ),
      ),
    );
  }
}

class StoryViewer extends StatefulWidget {
  final String name;
  final String? avatar;
  final List<String> mediaUrls;
  const StoryViewer({
    super.key,
    required this.name,
    this.avatar,
    this.mediaUrls = const [],
  });
  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer>
    with SingleTickerProviderStateMixin {
  int idx = 0;
  late final AnimationController _fadeCtrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 200))
    ..forward();

  bool _isVideo(String url) {
    final u = url.toLowerCase();
    if (u.startsWith('data:')) return u.startsWith('data:video');
    return u.contains('.mp4') ||
        u.contains('.webm') ||
        u.contains('.mov') ||
        u.contains('video');
  }

  Widget _storyImage(String url) {
    final u = url.trim();
    // Веб часто кладёт data:image/jpeg;base64,...
    if (u.startsWith('data:image')) {
      try {
        final comma = u.indexOf(',');
        if (comma < 0) throw Exception('bad data uri');
        final bytes = base64Decode(u.substring(comma + 1));
        return Image.memory(bytes,
            fit: BoxFit.contain, errorBuilder: (_, __, ___) => _fail(u));
      } catch (_) {
        return _fail(u);
      }
    }
    return Image.network(
      u,
      fit: BoxFit.contain,
      loadingBuilder: (_, child, p) {
        if (p == null) return child;
        return const Center(
            child: CircularProgressIndicator(color: Colors.white54));
      },
      errorBuilder: (_, __, ___) => _fail(u),
    );
  }

  Widget _fail(String u) {
    final short = u.length > 48 ? '${u.substring(0, 48)}…' : u;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.broken_image_outlined,
            color: Colors.white38, size: 48),
        const SizedBox(height: 12),
        const Text('Не загрузилось',
            style: TextStyle(color: Colors.white54)),
        const SizedBox(height: 8),
        Text(short,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white30, fontSize: 11)),
      ]),
    );
  }

  @override
  void dispose() {
    _fadeCtrl.dispose();
    super.dispose();
  }

  void _go(int next) {
    if (next < 0 || next >= widget.mediaUrls.length) return;
    setState(() => idx = next);
    _fadeCtrl
      ..value = 0
      ..forward();
  }

  @override
  Widget build(BuildContext context) {
    final urls = widget.mediaUrls;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(children: [
          if (urls.isEmpty)
            Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _Avatar(
                    name: widget.name,
                    color: SLineColors.accentA,
                    url: widget.avatar,
                    size: 80),
                const SizedBox(height: 16),
                Text(widget.name,
                    style:
                        const TextStyle(color: Colors.white, fontSize: 18)),
                const SizedBox(height: 8),
                const Text('Нет активных историй',
                    style: TextStyle(color: Colors.white54)),
              ]),
            )
          else
            GestureDetector(
              onTapUp: (d) {
                final w = MediaQuery.of(context).size.width;
                if (d.localPosition.dx > w / 2) {
                  _go(idx + 1);
                } else {
                  _go(idx - 1);
                }
              },
              child: FadeTransition(
                opacity: _fadeCtrl,
                child: Center(
                  child: _isVideo(urls[idx])
                      ? _NetVideo(url: urls[idx])
                      : _storyImage(urls[idx]),
                ),
              ),
            ),
          Positioned(
            top: 8,
            left: 0,
            right: 0,
            child: Row(children: [
              IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.pop(context)),
              Expanded(
                  child: Text(widget.name,
                      style: const TextStyle(color: Colors.white))),
              if (urls.isNotEmpty)
                Text('${idx + 1}/${urls.length}',
                    style: const TextStyle(color: Colors.white54)),
              const SizedBox(width: 12),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ── contacts ────────────────────────────────────────────────

// ── Telegram-style UI kit (mobile) ───────────────────────────
class _TgHeaderAction extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool filled;
  const _TgHeaderAction({required this.icon, required this.onTap, this.filled = false});
  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: Material(
        color: filled ? SLineColors.accentA : themeCtrl.input,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon,
                size: 20, color: filled ? Colors.white : themeCtrl.text),
          ),
        ),
      ),
    );
  }
}

class _TgSectionLabel extends StatelessWidget {
  final String text;
  const _TgSectionLabel(this.text);
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 16, 16, 6),
      child: Text(text.toUpperCase(),
          style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: .5,
              color: themeCtrl.muted)),
    );
  }
}

class _TgCard extends StatelessWidget {
  final Widget child;
  const _TgCard({required this.child});
  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: themeCtrl.panel,
          borderRadius: radius,
          border: Border.all(color: themeCtrl.line),
          boxShadow: themeCtrl.light
              ? [
                  BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 14,
                      offset: const Offset(0, 4)),
                ]
              : null,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(color: Colors.transparent, child: child),
        ),
      ),
    );
  }
}

class _TgRowDivider extends StatelessWidget {
  final double indent;
  const _TgRowDivider({this.indent = 66});
  @override
  Widget build(BuildContext context) => Divider(
      height: 1,
      thickness: 1,
      indent: indent,
      endIndent: 0,
      color: themeCtrl.line);
}

class _TgChevron extends StatelessWidget {
  const _TgChevron();
  @override
  Widget build(BuildContext context) => Icon(Icons.chevron_right_rounded,
      size: 22, color: themeCtrl.muted.withValues(alpha: 0.7));
}

class _TgEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  const _TgEmptyState(
      {required this.icon,
      required this.title,
      required this.subtitle,
      this.actionLabel,
      this.onAction});
  @override
  Widget build(BuildContext context) {
    final light = themeCtrl.light;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: light
                      ? const [Color(0xFFE3F2FD), Color(0xFFCFE6FB)]
                      : const [Color(0xFF1C2C3E), Color(0xFF142030)],
                ),
              ),
              child: Icon(icon,
                  size: 40, color: SLineColors.accentA.withValues(alpha: 0.9)),
            ),
            const SizedBox(height: 18),
            Text(title,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: themeCtrl.text)),
            const SizedBox(height: 6),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 13.5, height: 1.45, color: themeCtrl.muted)),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  backgroundColor: SLineColors.accentA,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 14.5),
                ),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _tgCallTime(int ms) {
  if (ms <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
    return '$hh:$mm';
  }
  const months = [
    '', 'янв', 'фев', 'мар', 'апр', 'мая', 'июн',
    'июл', 'авг', 'сен', 'окт', 'ноя', 'дек'
  ];
  return '${dt.day} ${months[dt.month]}';
}

String _tgContactsWord(int n) {
  final mod10 = n % 10;
  final mod100 = n % 100;
  if (mod10 == 1 && mod100 != 11) return 'контакт';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return 'контакта';
  }
  return 'контактов';
}

String _tgChatsWord(int n) {
  final mod10 = n % 10;
  final mod100 = n % 100;
  if (mod10 == 1 && mod100 != 11) return 'чат';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return 'чата';
  }
  return 'чатов';
}

String _tgCallsWord(int n) {
  final mod10 = n % 10;
  final mod100 = n % 100;
  if (mod10 == 1 && mod100 != 11) return 'звонок';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return 'звонка';
  }
  return 'звонков';
}

class CallsPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  const CallsPage({super.key, required this.user, this.myProfile});
  @override
  State<CallsPage> createState() => _CallsPageState();
}

class _CallsPageState extends State<CallsPage> {
  final Map<String, Future<Profile?>> _profileFutures = {};
  late final Stream<DatabaseEvent> _callsStream;
  /// Планшет: выбранный звонок в правой панели.
  String? _selectedCallId;
  /// Планшет: если в правой панели открыт чат с собеседником.
  Profile? _tabletChatPeer;

  @override
  void initState() {
    super.initState();
    _callsStream = FirebaseDatabase.instance
        .ref('calls')
        .orderByChild('ts')
        .limitToLast(50)
        .onValue;
  }

  Future<Profile?> _profile(String uid) {
    if (uid.isEmpty) return Future.value(null);
    return _profileFutures.putIfAbsent(uid, () => loadProfile(uid));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: themeCtrl,
      builder: (context, _) {
        final tablet = slineIsTabletSplit(MediaQuery.sizeOf(context));
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: StreamBuilder<DatabaseEvent>(
              stream: _callsStream,
              builder: (context, snap) {
                final raw = snap.data?.snapshot.value;
                final items = <Map<String, dynamic>>[];
                if (raw is Map) {
                  raw.forEach((k, v) {
                    if (v is Map) {
                      final m = Map<String, dynamic>.from(v);
                      m['_id'] = k.toString();
                      final a = m['from']?.toString() ?? '';
                      final b = m['to']?.toString() ?? '';
                      if (a == widget.user.uid || b == widget.user.uid) {
                        items.add(m);
                      }
                    }
                  });
                  items.sort((a, b) => ((b['ts'] as num?) ?? 0)
                      .compareTo((a['ts'] as num?) ?? 0));
                }
                final listPane = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                      child: Row(children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Звонки',
                                  style: TextStyle(
                                      fontSize: 30,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.6,
                                      color: themeCtrl.text)),
                              if (items.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 1),
                                  child: Text(
                                    '${items.length} ${_tgCallsWord(items.length)}',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        color: themeCtrl.muted),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ]),
                    ),
                    Expanded(
                      child: items.isEmpty
                          ? const _TgEmptyState(
                              icon: Icons.phone_in_talk_rounded,
                              title: 'Пока нет звонков',
                              subtitle:
                                  'Здесь появятся ваши недавние аудио- и видеозвонки',
                            )
                          : ListView(
                              padding: const EdgeInsets.only(bottom: 110),
                              children: [
                                _TgSectionLabel('Недавние · ${items.length}'),
                                _TgCard(
                                  child: Column(
                                    children: [
                                      for (var i = 0; i < items.length;
                                          i++) ...[
                                        if (i > 0)
                                          const _TgRowDivider(indent: 68),
                                        _CallRow(
                                          key: ValueKey(
                                              'call_${items[i]['_id']}'),
                                          item: items[i],
                                          user: widget.user,
                                          profile: _profile,
                                          tablet: tablet,
                                          selected: _selectedCallId ==
                                              items[i]['_id'],
                                          onSelect: () {
                                            setState(() {
                                              _selectedCallId =
                                                  items[i]['_id'];
                                              _tabletChatPeer = null;
                                            });
                                          },
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ],
                );

                if (!tablet) return listPane;

                Map<String, dynamic>? selected;
                for (final it in items) {
                  if (it['_id'] == _selectedCallId) {
                    selected = it;
                    break;
                  }
                }
                Widget right;
                if (selected == null) {
                  right = const _TabletEmptyPane(
                    key: ValueKey('calls_right_empty'),
                    title: 'Выберите звонок',
                    subtitle:
                        'История звонков всегда слева — выберите запись,\nчтобы увидеть подробности и открыть чат',
                    icon: Icons.phone_in_talk_outlined,
                  );
                } else {
                  final outgoing =
                      selected['from']?.toString() == widget.user.uid;
                  final peerUid = outgoing
                      ? (selected['to']?.toString() ?? '')
                      : (selected['from']?.toString() ?? '');
                  final chatPeer = _tabletChatPeer;
                  if (chatPeer != null && chatPeer.id == peerUid) {
                    right = KeyedSubtree(
                      key: ValueKey('calls_chat_$peerUid'),
                      child: _TabletChatPane(
                        key: ValueKey('calls_chat_pane_$peerUid'),
                        user: widget.user,
                        myProfile: widget.myProfile,
                        chatKey: dmPairKey(widget.user.uid, peerUid),
                        peer: chatPeer,
                        kindHint: 'dm',
                        entityIdHint: peerUid,
                      ),
                    );
                  } else {
                    right = _CallDetailPane(
                      key: ValueKey('call_detail_${selected['_id']}'),
                      item: selected,
                      user: widget.user,
                      profile: _profile,
                      onOpenProfile: (p) {
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ProfilePage(
                                user: widget.user,
                                profile: p,
                                isMe: false)));
                      },
                      onOpenChat: (p) {
                        if (peerUid.isEmpty) return;
                        setState(() => _tabletChatPeer = p);
                      },
                    );
                  }
                }
                return _SLineTabletSplit(list: listPane, right: right);
              },
            ),
          ),
        );
      },
    );
  }
}

class _CallRow extends StatelessWidget {
  final Map<String, dynamic> item;
  final User user;
  final Future<Profile?> Function(String uid) profile;
  final bool tablet;
  final bool selected;
  final VoidCallback? onSelect;
  const _CallRow(
      {super.key,
      required this.item,
      required this.user,
      required this.profile,
      this.tablet = false,
      this.selected = false,
      this.onSelect});

  @override
  Widget build(BuildContext context) {
    final myUid = user.uid;
    final outgoing = item['from']?.toString() == myUid;
    final peerUid = outgoing
        ? (item['to']?.toString() ?? '')
        : (item['from']?.toString() ?? '');
    final video = item['video'] == true;
    final status =
        (item['status'] ?? item['state'] ?? '').toString().toLowerCase();
    final missed = !outgoing &&
        (status.contains('miss') ||
            status.contains('declin') ||
            status.contains('cancel'));
    final ts = (item['ts'] as num?)?.toInt() ?? 0;
    final fallbackName = (item['peer_name'] ??
            item['name'] ??
            item['from_name'] ??
            '')
        .toString();
    return FutureBuilder<Profile?>(
      future: profile(peerUid),
      builder: (context, snap) {
        final p = snap.data;
        final name = p?.displayName ??
            (fallbackName.isNotEmpty
                ? fallbackName
                : (peerUid.isEmpty ? 'Звонок' : 'Пользователь'));
        final avatarColor = p?.colorValue ?? SLineColors.accentA;
        final kind = video ? 'Видеозвонок' : 'Аудиозвонок';
        final dir = outgoing ? 'Исходящий' : (missed ? 'Пропущенный' : 'Входящий');
        final badgeColor = missed
            ? SLineColors.danger
            : (outgoing ? const Color(0xFF34C759) : SLineColors.accentA);
        return Material(
          color: selected
              ? SLineColors.accentA.withValues(alpha: 0.12)
              : Colors.transparent,
          child: InkWell(
            onTap: tablet
                ? onSelect
                : (p == null
                    ? null
                    : () {
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ProfilePage(
                                user: user, profile: p, isMe: false)));
                      }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(children: [
              Stack(clipBehavior: Clip.none, children: [
                _Avatar(
                    name: name,
                    color: avatarColor,
                    url: p?.avatarUrl,
                    size: 48),
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: badgeColor,
                      shape: BoxShape.circle,
                      border: Border.all(color: themeCtrl.panel, width: 2),
                    ),
                    child: Icon(
                        video
                            ? Icons.videocam_rounded
                            : (outgoing
                                ? Icons.call_made_rounded
                                : Icons.call_received_rounded),
                        size: 12,
                        color: Colors.white),
                  ),
                ),
              ]),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: themeCtrl.text)),
                      const SizedBox(height: 2),
                      Row(children: [
                        Icon(
                            video
                                ? Icons.videocam_outlined
                                : Icons.phone_outlined,
                            size: 14,
                            color: missed ? SLineColors.danger : themeCtrl.muted),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text('$dir · $kind',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13.5,
                                  color: missed
                                      ? SLineColors.danger
                                      : themeCtrl.muted)),
                        ),
                      ]),
                    ]),
              ),
              const SizedBox(width: 8),
              Text(_tgCallTime(ts),
                  style: TextStyle(fontSize: 13, color: themeCtrl.muted)),
              const SizedBox(width: 2),
              const _TgChevron(),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// Планшет: правая панель с подробностями выбранного звонка.
class _CallDetailPane extends StatelessWidget {
  final Map<String, dynamic> item;
  final User user;
  final Future<Profile?> Function(String uid) profile;
  final ValueChanged<Profile> onOpenProfile;
  final ValueChanged<Profile> onOpenChat;
  const _CallDetailPane({
    super.key,
    required this.item,
    required this.user,
    required this.profile,
    required this.onOpenProfile,
    required this.onOpenChat,
  });

  Widget _infoRow(IconData icon, String label, String value, Color? color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        Icon(icon, size: 19, color: themeCtrl.muted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(label,
              style: TextStyle(fontSize: 14, color: themeCtrl.muted)),
        ),
        Text(value,
            style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: color ?? themeCtrl.text)),
      ]),
    );
  }

  Widget _action({
    required IconData icon,
    required String label,
    required bool filled,
    required VoidCallback onTap,
  }) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Material(
        color: filled ? SLineColors.accentA : themeCtrl.panel,
        shape: CircleBorder(
          side: filled
              ? BorderSide.none
              : BorderSide(color: themeCtrl.line, width: 1),
        ),
        elevation: 0,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 56,
            height: 56,
            child: Icon(icon,
                color: filled ? Colors.white : SLineColors.accentA, size: 24),
          ),
        ),
      ),
      const SizedBox(height: 6),
      Text(label,
          style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: filled ? SLineColors.accentA : themeCtrl.text)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final myUid = user.uid;
    final outgoing = item['from']?.toString() == myUid;
    final peerUid = outgoing
        ? (item['to']?.toString() ?? '')
        : (item['from']?.toString() ?? '');
    final video = item['video'] == true;
    final status =
        (item['status'] ?? item['state'] ?? '').toString().toLowerCase();
    final missed = !outgoing &&
        (status.contains('miss') ||
            status.contains('declin') ||
            status.contains('cancel'));
    final ts = (item['ts'] as num?)?.toInt() ?? 0;
    final fallbackName = (item['peer_name'] ??
            item['name'] ??
            item['from_name'] ??
            '')
        .toString();
    final kind = video ? 'Видеозвонок' : 'Аудиозвонок';
    final dir = outgoing ? 'Исходящий' : (missed ? 'Пропущенный' : 'Входящий');
    final dirColor = missed
        ? SLineColors.danger
        : (outgoing ? const Color(0xFF34C759) : SLineColors.accentA);

    return AnimatedBuilder(
      animation: themeCtrl,
      builder: (_, __) => ColoredBox(
        color: themeCtrl.bg,
        child: FutureBuilder<Profile?>(
          future: profile(peerUid),
          builder: (context, snap) {
            final p = snap.data;
            final name = p?.displayName ??
                (fallbackName.isNotEmpty
                    ? fallbackName
                    : (peerUid.isEmpty ? 'Звонок' : 'Пользователь'));
            final avatarColor = p?.colorValue ?? SLineColors.accentA;
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Avatar(
                          name: name,
                          color: avatarColor,
                          url: p?.avatarUrl,
                          size: 112),
                      const SizedBox(height: 16),
                      Text(name,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: themeCtrl.text)),
                      if (p != null && p.username.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text('@${p.username}',
                              style: TextStyle(
                                  fontSize: 14.5, color: themeCtrl.muted)),
                        ),
                      const SizedBox(height: 18),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(
                          color: themeCtrl.panel,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: themeCtrl.line),
                        ),
                        child: Column(children: [
                          _infoRow(
                              video
                                  ? Icons.videocam_rounded
                                  : Icons.phone_rounded,
                              'Тип',
                              kind,
                              null),
                          Divider(height: 1, color: themeCtrl.line),
                          _infoRow(
                              outgoing
                                  ? Icons.call_made_rounded
                                  : Icons.call_received_rounded,
                              'Направление',
                              dir,
                              dirColor),
                          Divider(height: 1, color: themeCtrl.line),
                          _infoRow(Icons.schedule_rounded, 'Время',
                              _tgCallTime(ts), null),
                          if (status.isNotEmpty) ...[
                            Divider(height: 1, color: themeCtrl.line),
                            _infoRow(Icons.info_outline_rounded, 'Статус',
                                status, missed ? SLineColors.danger : null),
                          ],
                        ]),
                      ),
                      const SizedBox(height: 22),
                      if (p != null)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _action(
                              icon: Icons.chat_bubble_rounded,
                              label: 'Написать',
                              filled: true,
                              onTap: () => onOpenChat(p),
                            ),
                            const SizedBox(width: 24),
                            _action(
                              icon: Icons.person_rounded,
                              label: 'Профиль',
                              filled: false,
                              onTap: () => onOpenProfile(p),
                            ),
                          ],
                        )
                      else if (peerUid.isNotEmpty &&
                          snap.connectionState == ConnectionState.waiting)
                        const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        Text('Профиль собеседника недоступен',
                            style: TextStyle(
                                fontSize: 13, color: themeCtrl.muted)),
                      const SizedBox(height: 16),
                      Text('Звонки временно отключены',
                          style: TextStyle(
                              fontSize: 12.5, color: themeCtrl.muted)),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class ContactsPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  const ContactsPage({super.key, required this.user, this.myProfile});
  @override
  State<ContactsPage> createState() => _ContactsPageState();
}

class _ContactsPageState extends State<ContactsPage> {
  List<Profile> contacts = [];
  /// Планшет: выбранный контакт/сущность в правой панели.
  _SLineTabletTarget? _tabletSelected;

  bool get _tablet => slineIsTabletSplit(MediaQuery.sizeOf(context));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final snap = await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}')
          .get();
      final list = <Profile>[];
      if (snap.exists && snap.value is Map) {
        for (final id in (snap.value as Map).keys) {
          final p = await loadProfile(id.toString());
          if (p != null) list.add(p);
        }
      }
      if (mounted) setState(() => contacts = list);
    } catch (_) {}
  }

  void _openContact(Profile p) {
    if (_tablet) {
      HapticFeedback.selectionClick();
      setState(() =>
          _tabletSelected = _SLineTabletTarget.dm(p, widget.user.uid));
      return;
    }
    final key = dmPairKey(widget.user.uid, p.id);
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatScreen(
            user: widget.user,
            peer: p,
            chatKey: key,
            myProfile: widget.myProfile)));
  }

  Future<void> _removeContact(Profile p) async {
    try {
      await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}/${p.id}')
          .remove();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      contacts.removeWhere((x) => x.id == p.id);
      if (_tabletSelected?.entityIdHint == p.id &&
          _tabletSelected?.kind == 'dm') {
        _tabletSelected = null;
      }
    });
  }

  void _openSearch() {
    final tablet = _tablet;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => SearchPage(
            user: widget.user,
            myProfile: widget.myProfile,
            onOpenChat: (p) async {
              try {
                await FirebaseDatabase.instance
                    .ref('my_contacts/${widget.user.uid}/${p.id}')
                    .set(true);
              } catch (_) {}
              if (!mounted) return;
              Navigator.of(context).pop();
              if (tablet) {
                setState(() => _tabletSelected =
                    _SLineTabletTarget.dm(p, widget.user.uid));
              }
              await _load();
            },
            onPickEntity: tablet
                ? (info) {
                    Navigator.of(context).pop();
                    if (!mounted) return;
                    setState(() =>
                        _tabletSelected = _SLineTabletTarget.entity(info));
                  }
                : null)));
  }

  Widget _contactRow(Profile p, bool tablet) {
    final dmKey = dmPairKey(widget.user.uid, p.id);
    final selected = tablet && _tabletSelected?.chatKey == dmKey;
    return Dismissible(
      key: ValueKey('c_${p.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: SLineColors.danger,
        child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
      ),
      confirmDismiss: (_) async {
        return await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Удалить контакт?'),
                content: Text('Убрать ${p.displayName} из контактов'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Отмена')),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Удалить',
                          style: TextStyle(color: SLineColors.danger))),
                ],
              ),
            ) ??
            false;
      },
      onDismissed: (_) => _removeContact(p),
      child: Material(
        color:
            selected ? SLineColors.accentA.withValues(alpha: 0.12) : Colors.transparent,
        child: InkWell(
          onTap: () => _openContact(p),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
            child: Row(children: [
              GestureDetector(
                onTap: () {
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => ProfilePage(
                          user: widget.user, profile: p, isMe: false)));
                },
                child: _Avatar(
                    name: p.displayName,
                    color: p.colorValue,
                    url: p.avatarUrl,
                    size: 52),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w600,
                              color: themeCtrl.text)),
                      const SizedBox(height: 2),
                      Text(p.username.isNotEmpty ? '@${p.username}' : 'в SLine',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13.5, color: themeCtrl.muted)),
                    ]),
              ),
              const SizedBox(width: 8),
              const _TgChevron(),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tablet = _tablet;
    final listPane = SafeArea(
      bottom: false,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Контакты',
                        style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            color: themeCtrl.text)),
                    if (contacts.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                            '${contacts.length} ${_tgContactsWord(contacts.length)}',
                            style: TextStyle(
                                fontSize: 12.5, color: themeCtrl.muted)),
                      ),
                  ]),
            ),
            _TgHeaderAction(icon: Icons.search_rounded, onTap: _openSearch),
            const SizedBox(width: 8),
            _TgHeaderAction(
                icon: Icons.person_add_alt_1_rounded,
                onTap: _openSearch,
                filled: true),
          ]),
        ),
        Expanded(
          child: contacts.isEmpty
              ? _TgEmptyState(
                  icon: Icons.people_alt_rounded,
                  title: 'Пока нет контактов',
                  subtitle:
                      'Найдите людей по имени или @username\nи добавьте их в контакты',
                  actionLabel: 'Найти людей',
                  onAction: _openSearch,
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: 110),
                  children: [
                    const _TgSectionLabel('Все контакты'),
                    _TgCard(
                      child: Column(children: [
                        for (var i = 0; i < contacts.length; i++) ...[
                          if (i > 0) const _TgRowDivider(indent: 78),
                          _contactRow(contacts[i], tablet),
                        ],
                      ]),
                    ),
                  ],
                ),
        ),
      ]),
    );

    if (!tablet) return listPane;

    final sel = _tabletSelected;
    Widget right;
    if (sel == null) {
      right = const _TabletEmptyPane(
        key: ValueKey('contacts_right_empty'),
        title: 'Выберите контакт',
        subtitle: 'Список контактов всегда слева — выберите человека,\nчтобы открыть чат',
        icon: Icons.people_outline_rounded,
      );
    } else {
      right = KeyedSubtree(
        key: ValueKey('contacts_right_${sel.kind}_${sel.chatKey}'),
        child: _TabletChatPane(
          key: ValueKey('contacts_pane_${sel.kind}_${sel.chatKey}'),
          user: widget.user,
          myProfile: widget.myProfile,
          chatKey: sel.chatKey,
          peer: sel.peer,
          kindHint: sel.kind,
          entityIdHint: sel.entityIdHint,
        ),
      );
    }
    return _SLineTabletSplit(list: listPane, right: right);
  }
}

// ── settings ────────────────────────────────────────────────
class _SettingEntry {
  final String id;
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback action;
  final bool danger;
  const _SettingEntry({
    required this.id,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.action,
    this.danger = false,
  });
}

/// Группа строк настроек: плоская панель без рамок, теней и градиентов.
class _SettingsGroup extends StatelessWidget {
  final List<Widget> children;
  const _SettingsGroup({required this.children});
  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          color: themeCtrl.panel,
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}

/// Заголовок раздела: обычный регистр, спокойный приглушённый цвет.
class _SettingsCaption extends StatelessWidget {
  final String text;
  const _SettingsCaption(this.text);
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(30, 18, 16, 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: themeCtrl.muted,
        ),
      ),
    );
  }
}

/// Одноцветная иконка в нейтральной подложке — без градиентов и «радуги».
class _SettingsIcon extends StatelessWidget {
  final IconData icon;
  final bool danger;
  const _SettingsIcon({required this.icon, this.danger = false});
  @override
  Widget build(BuildContext context) {
    final color = danger ? SLineColors.danger : themeCtrl.muted;
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: danger
            ? SLineColors.danger.withValues(alpha: 0.10)
            : themeCtrl.input,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, size: 18, color: color),
    );
  }
}

class _SettingsChevron extends StatelessWidget {
  const _SettingsChevron();
  @override
  Widget build(BuildContext context) => Icon(
        Icons.chevron_right_rounded,
        size: 20,
        color: themeCtrl.muted.withValues(alpha: 0.55),
      );
}

class SettingsPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  final VoidCallback onRefresh;
  const SettingsPage(
      {super.key,
      required this.user,
      this.myProfile,
      required this.onRefresh});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// Планшет: выбранный раздел настроек в правой панели.
  String? _detailId;

  List<_SettingEntry> _entries(BuildContext context) {
    final user = widget.user;
    final p = widget.myProfile;
    return [
      _SettingEntry(
        id: 'accounts',
        icon: Icons.switch_account_rounded,
        title: 'Аккаунты',
        subtitle: 'Добавить и переключить',
        action: () {
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => AccountsPage(user: user, myProfile: p),
          ));
        },
      ),
      _SettingEntry(
        id: 'sessions',
        icon: Icons.devices_other_rounded,
        title: 'Сеансы',
        subtitle: 'Устройства, с которых выполнен вход',
        action: () {
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => SessionsPage(user: user)));
        },
      ),
      _SettingEntry(
        id: 'secondpin',
        icon: Icons.pin_rounded,
        title: 'Второй пароль',
        subtitle: 'PIN вместо кода SLine / резервного',
        action: () {
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => SecondPinSettingsPage(user: user),
          ));
        },
      ),
      _SettingEntry(
        id: 'recovery',
        icon: Icons.vpn_key_rounded,
        title: 'Резервные коды',
        subtitle: 'Вход без доступа к SLine',
        action: () {
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => RecoveryCodesPage(user: user)));
        },
      ),
      _SettingEntry(
        id: 'appearance',
        icon: Icons.palette_rounded,
        title: 'Оформление',
        subtitle: 'Цвет пузырьков и обои чата',
        action: () {
          Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AppearancePage()));
        },
      ),
      _SettingEntry(
        id: 'notifications',
        icon: Icons.notifications_rounded,
        title: 'Уведомления',
        subtitle: 'Разрешения и звук',
        action: () async {
          await OneSignal.Notifications.requestPermission(true);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Разрешение запрошено')));
          }
        },
      ),
      _SettingEntry(
        id: 'privacy',
        icon: Icons.lock_rounded,
        title: 'Конфиденциальность',
        subtitle: 'Правила доступа к сообщениям',
        action: () {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Конфиденциальность'),
              content: const Text(
                  'Сообщения защищены правилами Firebase. Доступ только у авторизованных пользователей.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('OK')),
              ],
            ),
          );
        },
      ),
      _SettingEntry(
        id: 'data',
        icon: Icons.storage_rounded,
        title: 'Данные и память',
        subtitle: 'Временные файлы и кэш',
        action: () async {
          try {
            final dir = await getTemporaryDirectory();
            int bytes = 0;
            if (await dir.exists()) {
              await for (final f in dir.list(recursive: true)) {
                if (f is File) bytes += await f.length();
              }
            }
            final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
            if (context.mounted) {
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Кэш'),
                  content: Text('Временные файлы: $mb МБ'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Закрыть')),
                    TextButton(
                        onPressed: () async {
                          try {
                            if (await dir.exists()) {
                              await for (final f
                                  in dir.list(recursive: true)) {
                                if (f is File) await f.delete();
                              }
                            }
                          } catch (_) {}
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                        child: const Text('Очистить')),
                  ],
                ),
              );
            }
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('$e')));
            }
          }
        },
      ),
      _SettingEntry(
        id: 'posts',
        icon: Icons.dynamic_feed_rounded,
        title: 'Посты',
        subtitle: 'Лента и публикация',
        action: () {
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  PostsPage(user: user, myProfile: widget.myProfile)));
        },
      ),
      _SettingEntry(
        id: 'web',
        icon: Icons.language_rounded,
        title: 'Посмотреть веб-версию',
        subtitle: 'sline-chat.web.app',
        action: () async {
          final url = Uri.parse('https://sline-chat.web.app');
          if (await canLaunchUrl(url)) {
            await launchUrl(url, mode: LaunchMode.externalApplication);
          }
        },
      ),
      _SettingEntry(
        id: 'about',
        icon: Icons.info_rounded,
        title: 'О SLine',
        subtitle: 'Мессенджер SLine',
        action: () {
          showAboutDialog(
            context: context,
            applicationName: 'SLine',
            applicationVersion: '1.0',
            children: const [
              Text('Чаты, каналы, группы, истории.'),
            ],
          );
        },
      ),
      _SettingEntry(
        id: 'logout',
        icon: Icons.logout_rounded,
        title: 'Выйти',
        action: () => FirebaseAuth.instance.signOut(),
        danger: true,
      ),
    ];
  }

  void _editProfile(BuildContext context) {
    final p = widget.myProfile;
    if (p == null) return;
    Navigator.of(context)
        .push(MaterialPageRoute(
            builder: (_) =>
                ProfilePage(user: widget.user, profile: p, isMe: true)))
        .then((_) => widget.onRefresh());
  }

  Widget _row(BuildContext context, _SettingEntry e, bool tablet) {
    final selected = tablet && _detailId == e.id;
    return Material(
      color: selected
          ? SLineColors.accentA.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          if (tablet) {
            setState(() => _detailId = e.id);
          } else {
            e.action();
          }
        },
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              14, e.subtitle == null ? 13 : 9, 12, e.subtitle == null ? 13 : 9),
          child: Row(children: [
            _SettingsIcon(icon: e.icon, danger: e.danger),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.title,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: e.danger
                                ? SLineColors.danger
                                : themeCtrl.text)),
                    if (e.subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(e.subtitle!,
                            style: TextStyle(
                                fontSize: 13, color: themeCtrl.muted)),
                      ),
                  ]),
            ),
            if (!e.danger) const _SettingsChevron(),
          ]),
        ),
      ),
    );
  }

  Widget _group(BuildContext context, List<_SettingEntry> list, bool tablet) {
    return _SettingsGroup(
      children: [
        for (var i = 0; i < list.length; i++) ...[
          if (i > 0) const _TgRowDivider(indent: 56),
          _row(context, list[i], tablet),
        ],
      ],
    );
  }

  Widget _profileRow(BuildContext context, Profile? p, bool tablet) {
    final selected = tablet && _detailId == 'account';
    return Material(
      color: selected
          ? SLineColors.accentA.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          if (tablet) {
            setState(() => _detailId = 'account');
          } else {
            _editProfile(context);
          }
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(children: [
            _Avatar(
                name: p?.displayName ?? 'U',
                color: p?.colorValue ?? SLineColors.accentA,
                url: p?.avatarUrl,
                size: 58),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p?.displayName ?? 'User',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: themeCtrl.text)),
                    const SizedBox(height: 2),
                    Text(
                        p?.username.isNotEmpty == true
                            ? '@${p!.username}'
                            : (widget.user.email ??
                                widget.user.phoneNumber ??
                                'SLine'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13.5, color: themeCtrl.muted)),
                  ]),
            ),
            const _SettingsChevron(),
          ]),
        ),
      ),
    );
  }

  Widget _themeRow(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          themeCtrl.toggle();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 5, 10, 5),
          child: Row(children: [
            const _SettingsIcon(icon: Icons.light_mode_rounded),
            const SizedBox(width: 12),
            Expanded(
              child: Text('Светлая тема',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: themeCtrl.text)),
            ),
            Switch(
              value: themeCtrl.light,
              onChanged: (_) {
                HapticFeedback.selectionClick();
                themeCtrl.toggle();
              },
            ),
          ]),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, bool tablet) {
    final p = widget.myProfile;
    final entries = _entries(context);
    List<_SettingEntry> byIds(Set<String> ids) =>
        entries.where((e) => ids.contains(e.id)).toList();

    final account = byIds({'accounts', 'sessions', 'secondpin', 'recovery'});
    final main =
        byIds({'appearance', 'notifications', 'privacy', 'data', 'posts'});
    final more = byIds({'web', 'about'});
    final logout = byIds({'logout'});

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Text('Настройки',
                style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    color: themeCtrl.text)),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(top: 4, bottom: 120),
              children: [
                _SettingsGroup(children: [_profileRow(context, p, tablet)]),
                const _SettingsCaption('Аккаунт'),
                _group(context, account, tablet),
                const _SettingsCaption('Основные'),
                _SettingsGroup(
                  children: [
                    _themeRow(context),
                    const _TgRowDivider(indent: 56),
                    for (var i = 0; i < main.length; i++) ...[
                      if (i > 0) const _TgRowDivider(indent: 56),
                      _row(context, main[i], tablet),
                    ],
                  ],
                ),
                const _SettingsCaption('Ещё'),
                _group(context, more, tablet),
                const SizedBox(height: 14),
                _SettingsGroup(
                  children: [
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          if (tablet) {
                            setState(() => _detailId = 'logout');
                          } else {
                            for (final e in logout) {
                              e.action();
                            }
                          }
                        },
                        child: const SizedBox(
                          height: 52,
                          child: Center(
                            child: Text('Выйти',
                                style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: SLineColors.danger)),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetail(BuildContext context) {
    final id = _detailId;
    if (id == null) {
      return ColoredBox(
        key: const ValueKey('settings_right_empty'),
        color: themeCtrl.bg,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.settings_outlined,
                    size: 44,
                    color: themeCtrl.muted.withValues(alpha: 0.45)),
                const SizedBox(height: 14),
                Text('Настройки',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: themeCtrl.text)),
                const SizedBox(height: 6),
                Text('Выберите раздел слева — он откроется здесь',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 14, height: 1.4, color: themeCtrl.muted)),
              ],
            ),
          ),
        ),
      );
    }
    final p = widget.myProfile;
    final entries = _entries(context);
    IconData icon;
    String title;
    String subtitle;
    String description;
    String actionLabel;
    VoidCallback action;
    bool danger = false;
    if (id == 'account') {
      icon = Icons.person_outline;
      title = p?.displayName ?? 'Профиль';
      subtitle = p?.username.isNotEmpty == true
          ? '@${p!.username}'
          : (widget.user.email ?? '');
      description = widget.user.email ?? '';
      actionLabel = 'Редактировать профиль';
      action = () => _editProfile(context);
    } else {
      _SettingEntry? entry;
      for (final e in entries) {
        if (e.id == id) {
          entry = e;
          break;
        }
      }
      if (entry == null) {
        return ColoredBox(
          key: const ValueKey('settings_right_empty'),
          color: themeCtrl.bg,
          child: Center(
            child: Text('Выберите раздел слева',
                style: TextStyle(fontSize: 14, color: themeCtrl.muted)),
          ),
        );
      }
      icon = entry.icon;
      title = entry.title;
      subtitle = entry.subtitle ?? '';
      description = entry.subtitle ?? '';
      actionLabel = entry.danger ? 'Выйти' : 'Открыть';
      action = entry.action;
      danger = entry.danger;
    }
    return KeyedSubtree(
      key: ValueKey('settings_right_$id'),
      child: ColoredBox(
        color: themeCtrl.bg,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (id == 'account')
                    _Avatar(
                      name: p?.displayName ?? 'U',
                      color: p?.colorValue ?? SLineColors.accentA,
                      url: p?.avatarUrl,
                      size: 92,
                    )
                  else
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: themeCtrl.panel,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(icon,
                          size: 30,
                          color: danger
                              ? SLineColors.danger
                              : SLineColors.accentA),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: themeCtrl.text,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14.5, color: themeCtrl.muted),
                    ),
                  ],
                  if (description.isNotEmpty && description != subtitle) ...[
                    const SizedBox(height: 8),
                    Text(
                      description,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 13.5, height: 1.4, color: themeCtrl.muted),
                    ),
                  ],
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: action,
                      style: FilledButton.styleFrom(
                        backgroundColor: danger
                            ? SLineColors.danger
                            : SLineColors.accentA,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 15),
                      ),
                      child: Text(actionLabel),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tablet = slineIsTabletSplit(MediaQuery.sizeOf(context));
    return AnimatedBuilder(
      animation: themeCtrl,
      builder: (_, __) {
        final list = _buildList(context, tablet);
        if (!tablet) return list;
        return _SLineTabletSplit(list: list, right: _buildDetail(context));
      },
    );
  }
}

/// Цифровая клавиатура PIN (как системная)
class SLinePinPadPage extends StatefulWidget {
  final String title;
  final String subtitle;
  final int minLen;
  final int maxLen;
  const SLinePinPadPage({
    super.key,
    this.title = 'PIN',
    this.subtitle = '',
    this.minLen = 4,
    this.maxLen = 8,
  });
  @override
  State<SLinePinPadPage> createState() => _SLinePinPadPageState();
}

class _SLinePinPadPageState extends State<SLinePinPadPage> {
  String _pin = '';

  void _tap(String d) {
    if (_pin.length >= widget.maxLen) return;
    setState(() => _pin += d);
    HapticFeedback.selectionClick();
  }

  void _back() {
    if (_pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _submit() {
    if (_pin.length < widget.minLen) return;
    Navigator.pop(context, _pin);
  }

  @override
  Widget build(BuildContext context) {
    final dark = !themeCtrl.light;
    final bg = themeCtrl.bg;
    final keyBg = dark ? themeCtrl.input : themeCtrl.panel;
    final keyFg = themeCtrl.text;
    Widget key(String label, {VoidCallback? onTap, Widget? child}) {
      return Material(
        color: keyBg,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 76,
            height: 76,
            child: Center(
              child: child ??
                  Text(label,
                      style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w500,
                          color: keyFg)),
            ),
          ),
        ),
      );
    }

    final dots = List.generate(widget.maxLen, (i) {
      final on = i < _pin.length;
      return Container(
        width: 12,
        height: 12,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? SLineColors.accentA : keyFg.withValues(alpha: 0.2),
        ),
      );
    });

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.close, color: keyFg),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(widget.title, style: TextStyle(color: keyFg)),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, cons) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: cons.maxHeight),
              child: IntrinsicHeight(
                child: Column(
                  children: [
            const SizedBox(height: 24),
            if (widget.subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(widget.subtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: keyFg.withValues(alpha: 0.6))),
              ),
            const SizedBox(height: 28),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: dots),
            const Spacer(),
            for (final row in [
              ['1', '2', '3'],
              ['4', '5', '6'],
              ['7', '8', '9'],
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: row.map((n) => key(n, onTap: () => _tap(n))).toList(),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  key('', onTap: _back, child: Icon(Icons.backspace_outlined, color: keyFg)),
                  key('0', onTap: () => _tap('0')),
                  key('',
                      onTap: _pin.length >= widget.minLen ? _submit : null,
                      child: Icon(Icons.arrow_forward,
                          color: _pin.length >= widget.minLen
                              ? SLineColors.accentA
                              : keyFg.withValues(alpha: 0.3))),
                ],
              ),
            ),
          ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}


class AccountsPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  const AccountsPage({super.key, required this.user, this.myProfile});
  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  List<SLineSavedAccount> _list = [];
  bool _loading = true;
  String? _busyUid;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await SLineAccounts.load();
    // гарантируем текущий в списке (без пароля не добавим — только если уже был)
    if (mounted) {
      setState(() {
        _list = list;
        _loading = false;
      });
    }
  }

  Future<void> _switch(SLineSavedAccount acc) async {
    if (acc.uid == widget.user.uid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Уже этот аккаунт')),
      );
      return;
    }
    setState(() => _busyUid = acc.uid);
    final ok = await SLineAccounts.switchTo(acc);
    if (!mounted) return;
    setState(() => _busyUid = null);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Не удалось войти. Пароль изменился — войдите заново через «Добавить аккаунт».')),
      );
      return;
    }
    // AuthGate перестроит дерево
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _add() async {
    // выходим и открываем логин, текущий уже сохранён при прошлом входе
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Добавить аккаунт'),
        content: const Text(
          'Текущий аккаунт останется в списке. Вы выйдете на экран входа — войдите в другой аккаунт. Потом сможете переключаться в Настройках → Аккаунты.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Продолжить')),
        ],
      ),
    );
    if (ok != true) return;
    SLineAuthLock.pendingCode.value = false;
    SLineAuthLock.holdLogin.value = false;
    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) {}
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _remove(SLineSavedAccount acc) async {
    if (acc.uid == widget.user.uid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Нельзя удалить текущий. Сначала переключитесь.')),
      );
      return;
    }
    await SLineAccounts.removeUid(acc.uid);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Аккаунты')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Переключение без повторного поиска логина. Пароли хранятся только на этом устройстве.',
                  style: TextStyle(color: themeCtrl.muted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                ..._list.map((a) {
                  final current = a.uid == widget.user.uid;
                  return Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        child: Text(
                          (a.label.isNotEmpty ? a.label[0] : '?').toUpperCase(),
                        ),
                      ),
                      title: Text(
                        a.label,
                        style: TextStyle(
                          fontWeight:
                              current ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        current ? '${a.login} · сейчас' : a.login,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: _busyUid == a.uid
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!current)
                                  IconButton(
                                    icon: const Icon(Icons.swap_horiz),
                                    tooltip: 'Переключить',
                                    onPressed: () => _switch(a),
                                  ),
                                if (!current)
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline,
                                        color: SLineColors.danger),
                                    onPressed: () => _remove(a),
                                  ),
                              ],
                            ),
                      onTap: current ? null : () => _switch(a),
                    ),
                  );
                }),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _add,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Добавить аккаунт'),
                ),
              ],
            ),
    );
  }
}


class SecondPinSettingsPage extends StatefulWidget {
  final User user;
  const SecondPinSettingsPage({super.key, required this.user});
  @override
  State<SecondPinSettingsPage> createState() => _SecondPinSettingsPageState();
}

class _SecondPinSettingsPageState extends State<SecondPinSettingsPage> {
  bool? _has;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final h = await hasSecondPin(widget.user.uid);
    if (mounted) setState(() { _has = h; _loading = false; });
  }

  Future<void> _setPin() async {
    final p1 = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const SLinePinPadPage(
          title: 'Новый второй пароль',
          subtitle: 'Придумайте PIN (4–8 цифр)',
        ),
      ),
    );
    if (p1 == null || p1.length < 4) return;
    final p2 = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const SLinePinPadPage(
          title: 'Повтор PIN',
          subtitle: 'Введите тот же PIN ещё раз',
        ),
      ),
    );
    if (p2 != p1) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('PIN не совпал')),
        );
      }
      return;
    }
    await saveSecondPin(widget.user.uid, p1);
    if (mounted) {
      setState(() => _has = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Второй пароль сохранён')),
      );
    }
  }

  Future<void> _remove() async {
    final cur = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const SLinePinPadPage(
          title: 'Текущий PIN',
          subtitle: 'Подтвердите, чтобы удалить',
        ),
      ),
    );
    if (cur == null) return;
    if (!await verifySecondPin(widget.user.uid, cur)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Неверный PIN')),
        );
      }
      return;
    }
    await clearSecondPin(widget.user.uid);
    if (mounted) setState(() => _has = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Второй пароль')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'PIN можно ввести вместо кода из чата SLine или резервного кода при входе на новом устройстве.',
                  style: TextStyle(color: themeCtrl.muted),
                ),
                const SizedBox(height: 16),
                ListTile(
                  leading: const Icon(Icons.pin),
                  title: Text(_has == true ? 'Изменить PIN' : 'Установить PIN'),
                  onTap: _setPin,
                ),
                if (_has == true)
                  ListTile(
                    leading: const Icon(Icons.delete_outline, color: SLineColors.danger),
                    title: const Text('Удалить второй пароль',
                        style: TextStyle(color: SLineColors.danger)),
                    onTap: _remove,
                  ),
              ],
            ),
    );
  }
}

class BindEmailPage extends StatefulWidget {
  final User user;
  final Profile? profile;
  final VoidCallback? onDone;
  const BindEmailPage({super.key, required this.user, this.profile, this.onDone});
  @override
  State<BindEmailPage> createState() => _BindEmailPageState();
}

class _BindEmailPageState extends State<BindEmailPage> {
  final emailC = TextEditingController();
  final codeC = TextEditingController();
  String? _sentCode;
  bool _loading = false;
  String? _error;
  bool _codePhase = false;

  @override
  void dispose() {
    emailC.dispose();
    codeC.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final email = emailC.text.trim().toLowerCase();
    if (!email.contains('@') || email.endsWith('.local')) {
      setState(() => _error = 'Введите настоящий email');
      return;
    }
    setState(() { _loading = true; _error = null; });
    final code = generateLoginCode();
    final err = await slSendLoginEmailCode(email, code);
    if (err != null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Ошибка, код не отправился. $err';
        });
      }
      return;
    }
    _sentCode = code;
    try {
      await FirebaseDatabase.instance
          .ref('email_bind_codes/${widget.user.uid}')
          .set({
        'email': email,
        'code': code,
        'expires': DateTime.now()
            .add(const Duration(minutes: 15))
            .millisecondsSinceEpoch,
      });
    } catch (_) {}
    if (mounted) {
      setState(() {
        _loading = false;
        _codePhase = true;
      });
    }
  }

  Future<void> _confirm() async {
    final entered = codeC.text.trim();
    if (entered.isEmpty) return;
    setState(() { _loading = true; _error = null; });
    var ok = _sentCode != null && entered == _sentCode;
    if (!ok) {
      try {
        final s = await FirebaseDatabase.instance
            .ref('email_bind_codes/${widget.user.uid}')
            .get();
        if (s.exists && s.value is Map) {
          final m = Map<String, dynamic>.from(s.value as Map);
          ok = (m['code'] ?? '').toString() == entered;
          if (ok) {
            emailC.text = (m['email'] ?? emailC.text).toString();
          }
        }
      } catch (_) {}
    }
    if (!ok) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Неверный код';
        });
      }
      return;
    }
    final email = emailC.text.trim().toLowerCase();
    try {
      await profilesRef().child(widget.user.uid).update({
        'email': email,
        'email_bound': true,
        'email_bound_at': DateTime.now().millisecondsSinceEpoch,
      });
      try {
        await FirebaseDatabase.instance
            .ref('email_bind_codes/${widget.user.uid}')
            .remove();
      } catch (_) {}
      widget.onDone?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Почта привязана')),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Не удалось сохранить: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Привязать почту')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'К номеру нужно привязать email — для восстановления без SMS.',
            style: TextStyle(color: themeCtrl.muted),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: emailC,
            enabled: !_codePhase,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email',
              border: OutlineInputBorder(),
            ),
          ),
          if (_codePhase) ...[
            const SizedBox(height: 12),
            TextField(
              controller: codeC,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Код из письма',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: SLineColors.danger)),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _loading ? null : (_codePhase ? _confirm : _send),
            child: Text(_loading
                ? '…'
                : (_codePhase ? 'Подтвердить' : 'Отправить код')),
          ),
        ],
      ),
    );
  }
}


class RecoveryCodesPage extends StatefulWidget {
  final User user;
  const RecoveryCodesPage({super.key, required this.user});
  @override
  State<RecoveryCodesPage> createState() => _RecoveryCodesPageState();
}

class _RecoveryCodesPageState extends State<RecoveryCodesPage> {
  List<String>? freshCodes;
  bool loading = false;
  int unused = 0;

  @override
  void initState() {
    super.initState();
    _count();
  }

  Future<void> _count() async {
    try {
      final snap = await FirebaseDatabase.instance
          .ref('user_recovery_codes/${widget.user.uid}/hashes')
          .get();
      var n = 0;
      if (snap.exists && snap.value is Map) {
        for (final e in (snap.value as Map).entries) {
          if (e.value is Map && (e.value as Map)['used'] != true) n++;
        }
      }
      if (mounted) setState(() => unused = n);
    } catch (_) {}
  }

  Future<void> _regen() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Новые резервные коды?'),
        content: const Text(
          'Старые коды перестанут работать. Сохраните новые.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Сгенерировать')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => loading = true);
    try {
      final codes = generateRecoveryCodes();
      await saveRecoveryCodes(widget.user.uid, codes);
      if (mounted) {
        setState(() {
          freshCodes = codes;
          unused = codes.length;
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => loading = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Резервные коды')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Если потеряете устройство и не получите код в чате SLine — используйте резервный код при входе. Каждый код одноразовый.',
            style: TextStyle(color: themeCtrl.muted, height: 1.4),
          ),
          const SizedBox(height: 12),
          Text('Неиспользованных: $unused',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 20),
          if (freshCodes != null) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: themeCtrl.panel,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Сохраните сейчас — больше не покажем:',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  ...freshCodes!.map((c) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: SelectableText(
                          c,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.5,
                          ),
                        ),
                      )),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          FilledButton.icon(
            onPressed: loading ? null : _regen,
            icon: loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
            label: Text(freshCodes == null
                ? 'Сгенерировать коды'
                : 'Сгенерировать заново'),
          ),
        ],
      ),
    );
  }
}

class SessionsPage extends StatefulWidget {
  final User user;
  const SessionsPage({super.key, required this.user});
  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  List<Map<String, dynamic>> sessions = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => loading = true);
    final list = <Map<String, dynamic>>[];
    try {
      final snap = await FirebaseDatabase.instance
          .ref('user_sessions/${widget.user.uid}')
          .get();
      if (snap.exists && snap.value is Map) {
        for (final e in (snap.value as Map).entries) {
          if (e.value is! Map) continue;
          final m = Map<String, dynamic>.from(e.value as Map);
          m['_id'] = e.key.toString();
          list.add(m);
        }
      }
    } catch (_) {}
    list.sort((a, b) {
      final la = int.tryParse((a['last_active'] ?? 0).toString()) ?? 0;
      final lb = int.tryParse((b['last_active'] ?? 0).toString()) ?? 0;
      return lb.compareTo(la);
    });
    if (mounted) setState(() { sessions = list; loading = false; });
  }

  Future<void> _terminate(String id) async {
    try {
      await FirebaseDatabase.instance
          .ref('user_sessions/${widget.user.uid}/$id')
          .remove();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  String _fmt(int ms) {
    if (ms <= 0) return '—';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      appBar: AppBar(title: const Text('Сеансы')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : sessions.isEmpty
              ? Center(
                  child: Text('Нет активных сеансов',
                      style: TextStyle(color: themeCtrl.muted)))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: sessions.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final s = sessions[i];
                    final device = (s['device'] ?? s['platform'] ?? 'Устройство')
                        .toString();
                    final place = (s['place'] ?? s['country'] ?? s['ip'] ?? '—')
                        .toString();
                    final la = int.tryParse(
                            (s['last_active'] ?? 0).toString()) ??
                        0;
                    final id = (s['_id'] ?? '').toString();
                    return ListTile(
                      leading: Icon(
                        (s['platform']?.toString().toLowerCase() == 'web')
                            ? Icons.language
                            : Icons.phone_android,
                        color: SLineColors.accentA,
                      ),
                      title: Text(device,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('Место: $place\nАктивность: ${_fmt(la)}'),
                      isThreeLine: true,
                      trailing: IconButton(
                        icon: const Icon(Icons.logout, color: SLineColors.danger),
                        tooltip: 'Завершить сеанс',
                        onPressed: id.isEmpty ? null : () => _terminate(id),
                      ),
                    );
                  },
                ),
    );
  }
}


class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});
  static const bubblePresets = <(Color, Color, String)>[
    (Color(0xFF5B8CFF), Color(0xFF6D5DF6), 'Синий'),
    (Color(0xFF2ECC71), Color(0xFF27AE60), 'Зелёный'),
    (Color(0xFFE67E22), Color(0xFFD35400), 'Оранжевый'),
    (Color(0xFFE91E63), Color(0xFFC2185B), 'Розовый'),
    (Color(0xFF9B59B6), Color(0xFF8E44AD), 'Фиолетовый'),
    (Color(0xFF1ABC9C), Color(0xFF16A085), 'Бирюзовый'),
  ];
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      appBar: AppBar(title: const Text('Оформление')),
      body: AnimatedBuilder(
        animation: themeCtrl,
        builder: (_, __) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Цвет пузырьков',
                style: TextStyle(
                    fontWeight: FontWeight.w700, color: themeCtrl.text)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (a, b, name) in bubblePresets)
                  GestureDetector(
                    onTap: () => themeCtrl.setBubbleColors(a, b),
                    child: Container(
                      width: 100,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [a, b]),
                        borderRadius: BorderRadius.circular(12),
                        border: themeCtrl.bubbleMeA == a
                            ? Border.all(color: themeCtrl.text, width: 2)
                            : null,
                      ),
                      child: Text(name,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            Text('Обои чата',
                style: TextStyle(
                    fontWeight: FontWeight.w700, color: themeCtrl.text)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (var i = 0; i < ThemeController.wallpapers.length; i++)
                  GestureDetector(
                    onTap: () => themeCtrl.setWallpaper(i),
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: ThemeController.wallpapers[i] ?? themeCtrl.bg,
                        gradient: ThemeController.wallpaperGrads[i] == null
                            ? null
                            : LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: ThemeController.wallpaperGrads[i]!,
                              ),
                        borderRadius: BorderRadius.circular(10),
                        border: themeCtrl.wallpaperIndex == i
                            ? Border.all(color: SLineColors.accentA, width: 3)
                            : Border.all(color: themeCtrl.line),
                      ),
                      child: i == 0
                          ? Icon(Icons.block, color: themeCtrl.muted)
                          : null,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ── channel / group ──

// ═══════════════════════════════════════════════════════════════
// SLine Bots (как @BotFather + API как Telegram)
// ═══════════════════════════════════════════════════════════════

String generateSlineBotToken(String botId) {
  final rnd = List<int>.generate(24, (_) => math.Random.secure().nextInt(256));
  final secret = base64Url.encode(rnd).replaceAll('=', '');
  return '$botId:$secret';
}

class CreateBotPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  const CreateBotPage({super.key, required this.user, this.myProfile});
  @override
  State<CreateBotPage> createState() => _CreateBotPageState();
}

class _CreateBotPageState extends State<CreateBotPage> {
  final nameC = TextEditingController();
  final userC = TextEditingController();
  final descC = TextEditingController();
  String? avatarUrl;
  bool loading = false;

  @override
  void dispose() {
    nameC.dispose();
    userC.dispose();
    descC.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final x = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (x == null) return;
    setState(() => loading = true);
    try {
      final url = await B2Storage.uploadFile(
          File(x.path), 'bot_avatars', widget.user.uid);
      if (mounted) setState(() => avatarUrl = url);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _create() async {
    final name = nameC.text.trim();
    var uname = userC.text.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Введите имя бота')));
      return;
    }
    if (!uname.endsWith('bot')) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Username должен оканчиваться на «bot» (например mybot)')));
      return;
    }
    if (uname.length < 5) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Username слишком короткий')));
      return;
    }
    if (await isUsernameTaken(uname) || await isSlugTaken(uname)) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Такой @username уже занят')));
      return;
    }
    setState(() => loading = true);
    try {
      final botRef = FirebaseDatabase.instance.ref('bots').push();
      final botId = botRef.key!;
      final token = generateSlineBotToken(botId);
      final now = DateTime.now().toUtc().toIso8601String();
      await botRef.set({
        'owner_id': widget.user.uid,
        'name': name,
        'username': uname,
        'avatar_url': avatarUrl,
        'description': descC.text.trim(),
        'token': token,
        'created_at': now,
        'commands': {
          'start': 'Привет! Я $name. Напишите /help',
          'help': 'Команды: /start, /help',
        },
      });
      await profilesRef().child(botId).set({
        'first_name': name,
        'username': uname,
        'avatar_url': avatarUrl,
        'bio': descC.text.trim(),
        'is_bot': true,
        'owner_id': widget.user.uid,
        'created_at': now,
        'color': '#2AABEE',
      });
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => BotTokenPage(
          user: widget.user,
          botId: botId,
          botName: name,
          username: uname,
          token: token,
        ),
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка: $e')));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      appBar: AppBar(title: const Text('Новый бот')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Center(
                  child: GestureDetector(
                    onTap: _pickAvatar,
                    child: CircleAvatar(
                      radius: 48,
                      backgroundColor: SLineColors.accentA.withValues(alpha: 0.15),
                      backgroundImage:
                          avatarUrl != null ? NetworkImage(avatarUrl!) : null,
                      child: avatarUrl == null
                          ? const Icon(Icons.android, size: 40,
                              color: SLineColors.accentA)
                          : null,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Center(
                    child: Text('Нажмите, чтобы поставить аватарку',
                        style: TextStyle(fontSize: 12, color: Colors.grey))),
                const SizedBox(height: 20),
                TextField(
                  controller: nameC,
                  decoration: const InputDecoration(
                    labelText: 'Имя бота',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: userC,
                  decoration: const InputDecoration(
                    labelText: 'Username (обязан оканчиваться на bot)',
                    prefixText: '@',
                    border: OutlineInputBorder(),
                    helperText: 'Например: weather_bot, helperbot',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descC,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Описание (необязательно)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _create,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: SLineColors.accentA,
                  ),
                  child: const Text('Создать бота'),
                ),
              ],
            ),
    );
  }
}

class BotTokenPage extends StatelessWidget {
  final User user;
  final String botId;
  final String botName;
  final String username;
  final String token;
  const BotTokenPage({
    super.key,
    required this.user,
    required this.botId,
    required this.botName,
    required this.username,
    required this.token,
  });

  @override
  Widget build(BuildContext context) {
    final proxy = 'https://old-band-f00b.dimasik-228-dima-super.workers.dev';
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      appBar: AppBar(title: const Text('Токен бота')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Icon(Icons.verified_user, size: 56, color: Color(0xFF2AABEE)),
          const SizedBox(height: 12),
          Text('Бот @$username создан!',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(botName,
              textAlign: TextAlign.center,
              style: TextStyle(color: themeCtrl.text.withValues(alpha: 0.6))),
          const SizedBox(height: 20),
          const Text(
            'Это токен — пароль бота. Храните в секретах как SLINE_BOT_API.\n'
            'Никому не показывайте (кроме своих скриптов).',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: themeCtrl.light ? themeCtrl.input : themeCtrl.panel,
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(token,
                style: const TextStyle(
                    fontFamily: 'monospace', fontSize: 13, height: 1.35)),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: token));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Токен скопирован')));
              }
            },
            icon: const Icon(Icons.copy),
            label: const Text('Копировать токен'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final line = 'SLINE_BOT_API=$token';
              await Clipboard.setData(ClipboardData(text: line));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('SLINE_BOT_API=... скопировано')));
              }
            },
            icon: const Icon(Icons.key),
            label: const Text('Копировать SLINE_BOT_API=...'),
          ),
          const SizedBox(height: 24),
          const Text('Python (пример)',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF0D1117),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(
              'import os, requests\n'
              'TOKEN = os.environ["SLINE_BOT_API"]  # $token\n'
              'API = "$proxy/bot" + TOKEN\n\n'
              'r = requests.get(API + "/getMe")\n'
              'print(r.json())\n\n'
              '# отправить сообщение пользователю (после /start):\n'
              '# requests.post(API + "/sendMessage", json={\n'
              '#   "chat_id": "<user_uid>",\n'
              '#   "text": "Привет из SLine-бота!"\n'
              '# })',
              style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: Color(0xFF7EE787),
                  height: 1.4),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => BotVisualBuilderPage(
                    user: user, botId: botId, botName: botName),
              ));
            },
            icon: const Icon(Icons.widgets_outlined),
            label: const Text('Визуальное создание (как ManyBot)'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: SLineColors.accentA,
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Готово'),
          ),
        ],
      ),
    );
  }
}

class BotVisualBuilderPage extends StatefulWidget {
  final User user;
  final String botId;
  final String botName;
  const BotVisualBuilderPage(
      {super.key, required this.user, required this.botId, required this.botName});
  @override
  State<BotVisualBuilderPage> createState() => _BotVisualBuilderPageState();
}

class _BotVisualBuilderPageState extends State<BotVisualBuilderPage> {
  final startC = TextEditingController(text: 'Привет! Нажмите меню или напишите /help');
  final helpC = TextEditingController(text: 'Доступные команды: /start, /help');
  final customCmd = TextEditingController();
  final customReply = TextEditingController();
  Map<String, String> commands = {};
  bool loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final snap =
          await FirebaseDatabase.instance.ref('bots/${widget.botId}/commands').get();
      if (snap.exists && snap.value is Map) {
        final m = Map<String, dynamic>.from(snap.value as Map);
        commands = m.map((k, v) => MapEntry(k.toString(), v.toString()));
        startC.text = commands['start'] ?? startC.text;
        helpC.text = commands['help'] ?? helpC.text;
        if (mounted) setState(() {});
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    setState(() => loading = true);
    try {
      final map = Map<String, String>.from(commands);
      map['start'] = startC.text.trim();
      map['help'] = helpC.text.trim();
      if (customCmd.text.trim().isNotEmpty) {
        var c = customCmd.text.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
        if (c.startsWith('/')) c = c.substring(1);
        if (c.isNotEmpty) map[c] = customReply.text.trim();
      }
      await FirebaseDatabase.instance.ref('bots/${widget.botId}/commands').set(map);
      if (mounted) {
        setState(() => commands = map);
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Команды сохранены')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      appBar: AppBar(title: Text('Конструктор: ${widget.botName}')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text('Ответы на команды (без кода)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 12),
                TextField(
                  controller: startC,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '/start',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: helpC,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '/help',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('Своя команда',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                TextField(
                  controller: customCmd,
                  decoration: const InputDecoration(
                    labelText: 'Команда (например: weather)',
                    prefixText: '/',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: customReply,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Ответ бота',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (commands.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text('Уже задано:', style: TextStyle(fontWeight: FontWeight.w600)),
                  ...commands.entries.map((e) => ListTile(
                        dense: true,
                        title: Text('/${e.key}'),
                        subtitle: Text(e.value, maxLines: 2),
                      )),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _save,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: SLineColors.accentA,
                  ),
                  child: const Text('Сохранить'),
                ),
              ],
            ),
    );
  }
}


class CreateChannelPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  const CreateChannelPage({super.key, required this.user, this.myProfile});
  @override
  State<CreateChannelPage> createState() => _CreateChannelPageState();
}

class _CreateChannelPageState extends State<CreateChannelPage> {
  int step = 0;
  final nameC = TextEditingController();
  final descC = TextEditingController();
  final linkC = TextEditingController();
  String? avatarUrl;
  bool isPublic = true;
  bool loading = false;
  final selected = <String, Profile>{};
  List<Profile> contacts = [];

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  Future<void> _loadContacts() async {
    try {
      final snap = await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}')
          .get();
      final list = <Profile>[];
      if (snap.exists && snap.value is Map) {
        for (final id in (snap.value as Map).keys) {
          final p = await loadProfile(id.toString());
          if (p != null) list.add(p);
        }
      }
      if (mounted) setState(() => contacts = list);
    } catch (_) {}
  }

  Future<void> _pickAvatar() async {
    final x = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (x == null) return;
    setState(() => loading = true);
    try {
      final url = await B2Storage.uploadFile(
          File(x.path), 'channel_avatars', widget.user.uid);
      if (mounted) setState(() => avatarUrl = url);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _finish() async {
    final name = nameC.text.trim();
    if (name.isEmpty) return;
    setState(() => loading = true);
    try {
      final slug = (linkC.text.trim().isEmpty ? name : linkC.text.trim())
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9_-]'), '-')
          .replaceAll(RegExp(r'-+'), '-');
      if (slug.length < 3) {
        if (mounted) {
          setState(() => loading = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Username канала от 3 символов (a-z, 0-9)')));
        }
        return;
      }
      if (await isSlugTaken(slug) || await isUsernameTaken(slug)) {
        if (mounted) {
          setState(() => loading = false);
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Username @$slug уже занят')));
        }
        return;
      }
      final ref = FirebaseDatabase.instance.ref('channels').push();
      final id = ref.key!;
      final inviteCode = isPublic ? null : id;
      final payload = {
        'id': id,
        'name': name,
        'description': descC.text.trim(),
        'avatar_url': avatarUrl,
        'slug': slug,
        'username': slug,
        'public': isPublic,
        'is_public': isPublic,
        'admin_id': widget.user.uid,
        'owner_id': widget.user.uid,
        if (inviteCode != null) 'invite_code': inviteCode,
        'created_at': DateTime.now().toIso8601String(),
        'type': 'channel',
      };
      // Пишем в несколько путей — как на вебе (rules могут отличаться)
      Object? lastErr;
      for (final path in ['channels/$id', 'tables/channels/$id', 'groups/$id']) {
        try {
          await FirebaseDatabase.instance.ref(path).set({
            ...payload,
            if (path.startsWith('groups')) 'type': 'channel',
          });
          lastErr = null;
        } catch (e) {
          lastErr = e;
        }
      }
      try {
        await FirebaseDatabase.instance
            .ref('channel_members/$id/${widget.user.uid}')
            .set({'role': 'admin', 'muted': false});
      } catch (_) {}
      try {
        await FirebaseDatabase.instance
            .ref('group_members/$id/${widget.user.uid}')
            .set({'role': 'admin'});
      } catch (_) {}
      for (final uid in selected.keys) {
        try {
          await FirebaseDatabase.instance
              .ref('channel_members/$id/$uid')
              .set({'role': 'member', 'muted': false});
        } catch (_) {}
        try {
          await FirebaseDatabase.instance
              .ref('user_chat_index/$uid/c_$id')
              .set(true);
        } catch (_) {}
      }
      try {
        await FirebaseDatabase.instance
            .ref('user_chat_index/${widget.user.uid}/c_$id')
            .set(true);
      } catch (e) {
        lastErr = e;
      }
      if (!mounted) return;
      // Даже если второстепенные записи упали — открываем канал
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => ChannelScreen(
          user: widget.user,
          channelId: id,
          channelName: name,
          avatarUrl: avatarUrl,
          description: descC.text.trim(),
          isAdmin: true,
          isPublic: isPublic,
          slug: slug,
        ),
      ));
      if (inviteCode != null && mounted) {
        final link = 'https://sline-chat.web.app/join/$inviteCode';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ссылка: $link')),
        );
      }
      if (lastErr != null) {
        // не блокируем — только лог
        // ignore: avoid_print
        print('channel secondary write: $lastErr');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(permissionHelp(e)),
            duration: const Duration(seconds: 8),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      appBar: AppBar(title: Text(step == 0
          ? 'Новый канал'
          : step == 1
              ? 'Ссылка и доступ'
              : 'Подписчики')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : step == 0
              ? _step0()
              : step == 1
                  ? _step1()
                  : _step2(),
    );
  }

  Widget _step0() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: GestureDetector(
            onTap: _pickAvatar,
            child: avatarUrl != null
                ? _Avatar(name: 'C', color: SLineColors.accentA, url: avatarUrl, size: 96)
                : Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle, color: themeCtrl.input),
                    child: Icon(Icons.camera_alt, color: themeCtrl.muted),
                  ),
          ),
        ),
        const SizedBox(height: 20),
        TextField(
            controller: nameC,
            decoration: const InputDecoration(labelText: 'Название')),
        const SizedBox(height: 12),
        TextField(
            controller: descC,
            decoration: const InputDecoration(labelText: 'Описание'),
            maxLines: 3),
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: () {
            if (nameC.text.trim().isEmpty) return;
            setState(() => step = 1);
            if (linkC.text.isEmpty) {
              linkC.text = nameC.text
                  .trim()
                  .toLowerCase()
                  .replaceAll(RegExp(r'[^a-z0-9_-]'), '-');
            }
          },
          style: ElevatedButton.styleFrom(
              backgroundColor: SLineColors.accentA,
              foregroundColor: Colors.white),
          child: const Text('Продолжить'),
        ),
      ],
    );
  }

  Widget _step1() {
    final slug = linkC.text
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]'), '-');
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        TextField(
          controller: linkC,
          decoration: const InputDecoration(
            labelText: 'Ссылка',
            prefixText: 'sline-chat.web.app/@',
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Text('https://sline-chat.web.app/@$slug',
            style: TextStyle(fontSize: 12, color: themeCtrl.muted)),
        const SizedBox(height: 16),
        SwitchListTile(
          title: const Text('Публичный канал'),
          subtitle: Text(isPublic
              ? 'Любой может найти и подписаться'
              : 'Только по приглашению'),
          value: isPublic,
          onChanged: (v) => setState(() => isPublic = v),
        ),
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: () => setState(() => step = 2),
          style: ElevatedButton.styleFrom(
              backgroundColor: SLineColors.accentA,
              foregroundColor: Colors.white),
          child: const Text('Продолжить'),
        ),
      ],
    );
  }

  Widget _step2() {
    return Column(children: [
      Expanded(
        child: ListView.builder(
          itemCount: contacts.length,
          itemBuilder: (_, i) {
            final p = contacts[i];
            final on = selected.containsKey(p.id);
            return CheckboxListTile(
              value: on,
              onChanged: (v) {
                setState(() {
                  if (v == true) {
                    selected[p.id] = p;
                  } else {
                    selected.remove(p.id);
                  }
                });
              },
              secondary: _Avatar(
                  name: p.displayName, color: p.colorValue, url: p.avatarUrl),
              title: Text(p.displayName),
              subtitle: Text('@${p.username}'),
            );
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _finish,
            style: ElevatedButton.styleFrom(
                backgroundColor: SLineColors.accentA,
                foregroundColor: Colors.white),
            child: const Text('Завершить'),
          ),
        ),
      ),
    ]);
  }
}

class CreateGroupPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  const CreateGroupPage({super.key, required this.user, this.myProfile});
  @override
  State<CreateGroupPage> createState() => _CreateGroupPageState();
}

class _CreateGroupPageState extends State<CreateGroupPage> {
  int step = 0;
  final nameC = TextEditingController();
  final descC = TextEditingController();
  final linkC = TextEditingController();
  String? avatarUrl;
  bool loading = false;
  bool isPublic = true;
  final selected = <String, Profile>{};
  List<Profile> contacts = [];

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  Future<void> _loadContacts() async {
    try {
      final snap = await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}')
          .get();
      final list = <Profile>[];
      if (snap.exists && snap.value is Map) {
        for (final id in (snap.value as Map).keys) {
          final p = await loadProfile(id.toString());
          if (p != null) list.add(p);
        }
      }
      if (mounted) setState(() => contacts = list);
    } catch (_) {}
  }

  Future<void> _pickAvatar() async {
    final x = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (x == null) return;
    setState(() => loading = true);
    try {
      final url = await B2Storage.uploadFile(
          File(x.path), 'group_avatars', widget.user.uid);
      if (mounted) setState(() => avatarUrl = url);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _finish() async {
    final name = nameC.text.trim();
    if (name.isEmpty || selected.isEmpty) return;
    setState(() => loading = true);
    try {
      final ref = FirebaseDatabase.instance.ref('groups').push();
      final id = ref.key!;
      final key = 'g_$id';
      // username только латиница (a-z0-9_)
      var slug = linkC.text
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9_]'), '');
      if (slug.isEmpty) {
        slug = name
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9_]'), '');
      }
      if (slug.isEmpty) slug = id;
      if (slug.length >= 3 &&
          (await isSlugTaken(slug) || await isUsernameTaken(slug))) {
        if (mounted) {
          setState(() => loading = false);
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Username @$slug уже занят')));
        }
        return;
      }
      final inviteCode = isPublic ? null : id;
      final payload = {
        'id': id,
        'name': name,
        'description': descC.text.trim(),
        'avatar_url': avatarUrl,
        'username': slug,
        'slug': slug,
        'public': isPublic,
        'is_public': isPublic,
        if (inviteCode != null) 'invite_code': inviteCode,
        'admin_id': widget.user.uid,
        'owner_id': widget.user.uid,
        'created_at': DateTime.now().toIso8601String(),
        'type': 'group',
      };
      Object? lastErr;
      for (final path in ['groups/$id', 'tables/groups/$id']) {
        try {
          await FirebaseDatabase.instance.ref(path).set(payload);
          lastErr = null;
        } catch (e) {
          lastErr = e;
        }
      }
      final members = {widget.user.uid: true};
      for (final uid in selected.keys) {
        members[uid] = true;
      }
      // Сначала членство, потом индексы: rules разрешают писать чужой
      // индекс только тем, кто уже состоит в группе.
      try {
        await FirebaseDatabase.instance.ref('group_members/$id').set(members);
      } catch (_) {
        // fallback per-member
        for (final uid in members.keys) {
          try {
            await FirebaseDatabase.instance
                .ref('group_members/$id/$uid')
                .set({'role': uid == widget.user.uid ? 'admin' : 'member'});
          } catch (_) {}
        }
      }
      for (final uid in selected.keys) {
        try {
          await FirebaseDatabase.instance
              .ref('user_chat_index/$uid/$key')
              .set(true);
        } catch (_) {}
      }
      try {
        await FirebaseDatabase.instance
            .ref('user_chat_index/${widget.user.uid}/$key')
            .set(true);
      } catch (e) {
        lastErr = e;
      }
      if (!mounted) return;
      final peer = Profile(
        id: key,
        firstName: name,
        username: slug,
        avatarUrl: avatarUrl,
        color: '#6D5DF6',
        bio: widget.user.uid,
      );
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => ChatScreen(
          user: widget.user,
          peer: peer,
          chatKey: key,
          myProfile: widget.myProfile,
        ),
      ));
      if (inviteCode != null && mounted) {
        final link = 'https://sline-chat.web.app/join/$inviteCode';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ссылка-приглашение: $link')),
        );
      }
      if (lastErr != null) {
        // ignore: avoid_print
        print('group secondary write: $lastErr');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(permissionHelp(e)),
            duration: const Duration(seconds: 8),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      appBar: AppBar(
          title: Text(step == 0 ? 'Новая группа' : 'Участники')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : step == 0
              ? ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Center(
                      child: GestureDetector(
                        onTap: _pickAvatar,
                        child: avatarUrl != null
                            ? _Avatar(
                                name: 'G',
                                color: SLineColors.accentB,
                                url: avatarUrl,
                                size: 96)
                            : Container(
                                width: 96,
                                height: 96,
                                decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: themeCtrl.input),
                                child: Icon(Icons.camera_alt,
                                    color: themeCtrl.muted),
                              ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                        controller: nameC,
                        decoration:
                            const InputDecoration(labelText: 'Название')),
                    const SizedBox(height: 12),
                    TextField(
                        controller: descC,
                        decoration:
                            const InputDecoration(labelText: 'Описание'),
                        maxLines: 3),
                    const SizedBox(height: 12),
                    TextField(
                      controller: linkC,
                      decoration: const InputDecoration(
                        labelText: 'Username (латиница)',
                        prefixText: '@',
                        helperText: 'Только a-z, 0-9, _',
                      ),
                      onChanged: (v) {
                        final clean = v
                            .toLowerCase()
                            .replaceAll(RegExp(r'[^a-z0-9_]'), '');
                        if (clean != v) {
                          linkC.value = TextEditingValue(
                            text: clean,
                            selection: TextSelection.collapsed(
                                offset: clean.length),
                          );
                        }
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Публичная группа'),
                      subtitle: Text(isPublic
                          ? 'Доступна в поиске'
                          : 'Только по ссылке'),
                      value: isPublic,
                      onChanged: (v) => setState(() => isPublic = v),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: () {
                        if (nameC.text.trim().isEmpty) return;
                        setState(() => step = 1);
                      },
                      style: ElevatedButton.styleFrom(
                          backgroundColor: SLineColors.accentA,
                          foregroundColor: Colors.white),
                      child: const Text('Продолжить'),
                    ),
                  ],
                )
              : Column(children: [
                  Expanded(
                    child: ListView.builder(
                      itemCount: contacts.length,
                      itemBuilder: (_, i) {
                        final p = contacts[i];
                        final on = selected.containsKey(p.id);
                        return CheckboxListTile(
                          value: on,
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                selected[p.id] = p;
                              } else {
                                selected.remove(p.id);
                              }
                            });
                          },
                          secondary: _Avatar(
                              name: p.displayName,
                              color: p.colorValue,
                              url: p.avatarUrl),
                          title: Text(p.displayName),
                          subtitle: Text('@${p.username}'),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed:
                            selected.isEmpty ? null : _finish,
                        style: ElevatedButton.styleFrom(
                            backgroundColor: SLineColors.accentA,
                            foregroundColor: Colors.white),
                        child: const Text('Завершить'),
                      ),
                    ),
                  ),
                ]),
    );
  }
}

class ChannelScreen extends StatefulWidget {
  final User user;
  final String channelId;
  final String channelName;
  final String? avatarUrl;
  final String description;
  final bool isAdmin;
  final bool isPublic;
  final String slug;
  /// Ключ чата в chat_msgs / user_chat_index (для веб-каналов может быть g_...).
  final String? chatKey;
  /// Встроенный режим (правая панель планшета): без кнопки «назад».
  final bool embedded;
  const ChannelScreen({
    super.key,
    required this.user,
    required this.channelId,
    required this.channelName,
    this.avatarUrl,
    this.description = '',
    this.isAdmin = false,
    this.isPublic = true,
    this.slug = '',
    this.chatKey,
    this.embedded = false,
  });
  @override
  State<ChannelScreen> createState() => _ChannelScreenState();
}

class _ChannelScreenState extends State<ChannelScreen> {
  final msgCtrl = TextEditingController();
  final scrollCtrl = ScrollController();
  List<ChatMessage> messages = [];
  StreamSubscription? sub;
  bool subscribed = true;
  bool _memberReady = false;
  bool muted = false;
  bool sending = false;
  bool _msgsReady = false;
  bool _showScrollDown = false;
  /// Свайп всего экрана вправо → назад к списку (как в ChatScreen)
  double _pageDx = 0;

  String get chatKey {
    final k = (widget.chatKey ?? '').trim();
    return k.isNotEmpty ? k : 'c_${widget.channelId}';
  }

  @override
  void initState() {
    super.initState();
    scrollCtrl.addListener(_onScroll);
    _loadMember();
    sub = chatMsgsRef(chatKey).limitToLast(200).onValue.listen((ev) {
      final list = <ChatMessage>[];
      if (ev.snapshot.exists && ev.snapshot.value is Map) {
        for (final e
            in Map<String, dynamic>.from(ev.snapshot.value as Map).entries) {
          if (e.value is Map) {
            list.add(ChatMessage.fromMap(
                e.key, Map<String, dynamic>.from(e.value as Map)));
          }
        }
      }
      list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      if (!mounted) return;
      final atBottom = !scrollCtrl.hasClients ||
          (scrollCtrl.position.maxScrollExtent - scrollCtrl.offset) < 120;
      setState(() {
        messages = list;
        _msgsReady = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scrollCtrl.hasClients && atBottom) {
          scrollCtrl.jumpTo(scrollCtrl.position.maxScrollExtent);
        }
      });
    }, onError: (e) {
      if (!mounted) return;
      setState(() => _msgsReady = true);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
    });
  }

  void _onScroll() {
    if (!scrollCtrl.hasClients) return;
    final max = scrollCtrl.position.maxScrollExtent;
    final show = max > 200 && (max - scrollCtrl.offset) > 280;
    if (show != _showScrollDown && mounted) {
      setState(() => _showScrollDown = show);
    }
  }

  Future<void> _loadMember() async {
    var subbed = true;
    var isMuted = muted;
    try {
      final snap = await FirebaseDatabase.instance
          .ref('channel_members/${widget.channelId}/${widget.user.uid}')
          .get();
      if (snap.exists && snap.value is Map) {
        final m = Map<String, dynamic>.from(snap.value as Map);
        subbed = true;
        isMuted = m['muted'] == true;
      } else {
        subbed = false;
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      subscribed = subbed;
      muted = isMuted;
      _memberReady = true;
    });
  }

  Future<void> _subscribe() async {
    try {
      await FirebaseDatabase.instance
          .ref('channel_members/${widget.channelId}/${widget.user.uid}')
          .set({'role': 'member', 'muted': false});
      await FirebaseDatabase.instance
          .ref('user_chat_index/${widget.user.uid}/$chatKey')
          .set(true);
      if (!mounted) return;
      setState(() {
        subscribed = true;
        muted = false;
        _memberReady = true;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
    }
  }

  Future<void> _toggleMute() async {
    final next = !muted;
    try {
      await FirebaseDatabase.instance
          .ref('channel_members/${widget.channelId}/${widget.user.uid}/muted')
          .set(next);
      if (mounted) setState(() => muted = next);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
    }
  }

  Future<void> _send() async {
    if (!widget.isAdmin || sending) return;
    final t = msgCtrl.text.trim();
    if (t.isEmpty) return;
    setState(() => sending = true);
    msgCtrl.clear();
    try {
      final ref = chatMsgsRef(chatKey).push();
      final now = DateTime.now();
      await ref.set({
        'id': ref.key,
        'sender_id': widget.user.uid,
        'content': t,
        'type': 'text',
        'created_at': now.toIso8601String(),
        'created_at_ms': now.millisecondsSinceEpoch,
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(permissionHelp(e))));
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  void dispose() {
    sub?.cancel();
    msgCtrl.dispose();
    scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    final embedded = widget.embedded;
    final wall = themeCtrl.chatWallpaper ??
        (themeCtrl.light
            ? const Color(0xFFC8E6C9)
            : const Color(0xFF1A1F18));
    // Как в ChatScreen: свайп вправо закрывает канал (кроме планшетной панели).
    return GestureDetector(
      onHorizontalDragUpdate: embedded
          ? null
          : (d) {
              if (d.delta.dx <= 0 && _pageDx <= 0) return;
              setState(() {
                _pageDx = (_pageDx + d.delta.dx).clamp(0.0, screenW);
              });
            },
      onHorizontalDragEnd: embedded
          ? null
          : (d) {
              final v = d.primaryVelocity ?? 0;
              if (_pageDx > screenW * 0.28 || v > 700) {
                Navigator.of(context).maybePop();
              } else {
                setState(() => _pageDx = 0);
              }
            },
      child: Transform.translate(
        offset: Offset(embedded ? 0 : _pageDx, 0),
        child: Material(
          elevation: !embedded && _pageDx > 0 ? 12 : 0,
          shadowColor: Colors.black54,
          color: wall,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            resizeToAvoidBottomInset: true,
            extendBodyBehindAppBar: true,
            appBar: _buildAppBar(context),
            body: Stack(children: [
              Positioned.fill(
                child: Image.asset(
                  themeCtrl.light
                      ? 'assets/wallpapers/chat_doodle.jpg'
                      : 'assets/wallpapers/chat_doodle_dark.jpg',
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                  errorBuilder: (_, __, ___) => CustomPaint(
                    painter: _ChatDoodlePainter(
                      base: themeCtrl.chatWallpaper ??
                          (themeCtrl.light
                              ? const Color(0xFFC8E6C9)
                              : const Color(0xFF0A0E12)),
                      light: themeCtrl.light,
                    ),
                  ),
                ),
              ),
              if (!themeCtrl.light)
                Positioned.fill(
                  child:
                      Container(color: Colors.black.withValues(alpha: 0.35)),
                ),
              Column(children: [
                Expanded(
                  child: Stack(children: [
                    Positioned.fill(child: _buildListBody()),
                    if (_showScrollDown)
                      Positioned(
                        right: 14,
                        bottom: 84 + MediaQuery.of(context).padding.bottom,
                        child: Material(
                          color: themeCtrl.light
                              ? Colors.white.withValues(alpha: 0.72)
                              : const Color(0xFF2A2F38)
                                  .withValues(alpha: 0.85),
                          shape: const CircleBorder(),
                          elevation: 2,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () {
                              if (scrollCtrl.hasClients) {
                                scrollCtrl.animateTo(
                                  scrollCtrl.position.maxScrollExtent,
                                  duration: const Duration(milliseconds: 280),
                                  curve: Curves.easeOutCubic,
                                );
                              }
                            },
                            child: const SizedBox(
                              width: 44,
                              height: 44,
                              child: Icon(Icons.arrow_downward_rounded,
                                  size: 22),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _buildBottomBar(),
                    ),
                  ]),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  void _openInfo() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChannelInfoPage(
        channelId: widget.channelId,
        chatKey: chatKey,
        name: widget.channelName,
        avatarUrl: widget.avatarUrl,
        description: widget.description,
        isPublic: widget.isPublic,
        slug: widget.slug,
        isAdmin: widget.isAdmin,
        user: widget.user,
      ),
    ));
  }

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    final slug = widget.slug.trim();
    final status = slug.isNotEmpty && slug != 'channel' ? '@$slug' : 'канал';
    return PreferredSize(
      preferredSize: const Size.fromHeight(kToolbarHeight + 0.7),
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: AppBar(
            elevation: 0,
            scrolledUnderElevation: 0,
            backgroundColor: (themeCtrl.light
                    ? Colors.white
                    : const Color(0xFF17212B))
                .withValues(alpha: themeCtrl.light ? 0.88 : 0.92),
            surfaceTintColor: Colors.transparent,
            shadowColor: Colors.transparent,
            automaticallyImplyLeading: false,
            titleSpacing: 0,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(0.7),
              child: Container(height: 0.7, color: themeCtrl.line),
            ),
            title: Row(children: [
              if (!widget.embedded)
                IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new_rounded,
                      size: 22, color: SLineColors.accentA),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              else
                const SizedBox(width: 8),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openInfo,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.channelName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          color: themeCtrl.text,
                        ),
                      ),
                      Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: themeCtrl.muted),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onTap: _openInfo,
                  child: _Avatar(
                    name: widget.channelName,
                    color: SLineColors.accentB,
                    url: widget.avatarUrl,
                    size: 38,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _buildListBody() {
    final topInset = MediaQuery.of(context).padding.top;
    if (!_msgsReady) {
      return const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (messages.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: topInset + kToolbarHeight),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.campaign_outlined, size: 48, color: themeCtrl.muted),
              const SizedBox(height: 12),
              Text(
                'Пока нет публикаций',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: themeCtrl.text,
                ),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  'Администраторы ещё не опубликовали посты.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: themeCtrl.muted),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      controller: scrollCtrl,
      padding: EdgeInsets.fromLTRB(
        12,
        8 + topInset + kToolbarHeight,
        12,
        94 + MediaQuery.of(context).padding.bottom,
      ),
      itemCount: messages.length,
      itemBuilder: (_, i) {
        final m = messages[i];
        final me = m.senderId == widget.user.uid && !m.fromSline;
        return TweenAnimationBuilder<double>(
          key: ValueKey('chmsg_${widget.channelId}_${m.id}'),
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          builder: (_, t, child) => Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(me ? 16 * (1 - t) : -16 * (1 - t), 8 * (1 - t)),
              child: child,
            ),
          ),
          child: _buildMessageBubble(m, me),
        );
      },
    );
  }

  Widget _buildMessageBubble(ChatMessage m, bool me) {
    final plain = sanitizeChatText(m.content).trim();
    final isGame = TgEmojiGame.detect(plain) != null;
    final isMedia = m.type == 'image' ||
        m.type == 'video' ||
        m.type == 'gif' ||
        m.type == 'sticker' ||
        m.type == 'circle';
    final noBubble = isMedia || m.type == 'gift' || isGame;
    final showTime = m.timeLabel.isNotEmpty && !isMedia && m.type != 'gift';
    final replyVisible = (m.replyPreview != null || m.replyToId != null) &&
        m.type != 'circle';
    final w = MediaQuery.of(context).size.width;
    return Align(
      alignment: m.type == 'gift'
          ? Alignment.center
          : (me ? Alignment.centerRight : Alignment.centerLeft),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        constraints: BoxConstraints(
          maxWidth: w * (m.type == 'gift' ? 0.7 : 0.78),
        ),
        padding: noBubble
            ? EdgeInsets.zero
            : const EdgeInsets.fromLTRB(14, 10, 14, 8),
        decoration: noBubble
            ? const BoxDecoration(color: Colors.transparent)
            : BoxDecoration(
                gradient: me
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [themeCtrl.bubbleMeA, themeCtrl.bubbleMeB],
                      )
                    : null,
                color: me ? null : themeCtrl.bubbleThem,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(16),
                  topRight: const Radius.circular(16),
                  bottomLeft: Radius.circular(me ? 16 : 4),
                  bottomRight: Radius.circular(me ? 4 : 16),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                        alpha: themeCtrl.light ? 0.08 : 0.28),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
                border: me
                    ? null
                    : Border.all(
                        color: themeCtrl.light
                            ? Colors.black.withValues(alpha: 0.04)
                            : Colors.white.withValues(alpha: 0.05),
                      ),
              ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (replyVisible)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(6),
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color: me ? Colors.white70 : SLineColors.accentA,
                      width: 3,
                    ),
                  ),
                  color: Colors.black12,
                ),
                child: Text(
                  m.replyPreview ?? 'Сообщение',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: me ? Colors.white70 : themeCtrl.muted,
                  ),
                ),
              ),
            _buildMessageContent(m, me),
            if (showTime)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: Text(
                    m.timeLabel,
                    style: TextStyle(
                      fontSize: 10,
                      color: me ? Colors.white70 : themeCtrl.muted,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageContent(ChatMessage m, bool me) {
    switch (m.type) {
      case 'image':
      case 'gif':
      case 'sticker':
        return _buildChannelImage(m, me);
      case 'video':
      case 'circle':
        final vu = normalizeMediaUrl(m.fileUrl ?? '');
        if (vu.isEmpty) {
          return Text(m.type == 'circle' ? '⭕ Кружок' : '🎬 Видео',
              style: TextStyle(color: me ? Colors.white : themeCtrl.text));
        }
        return _NetVideo(url: vu, circle: m.type == 'circle');
      case 'file':
        return _buildChannelFile(m, me);
      case 'voice':
        return _buildChannelVoice(m, me);
      case 'gift':
        return _buildChannelGift(m, me);
      case 'location':
        return _buildChannelLocation(m, me);
      case 'poll':
        return _buildChannelPoll(m, me);
      default:
        final plain = sanitizeChatText(m.content).trim();
        final game = TgEmojiGame.detect(plain);
        if (game != null) return TgEmojiGame(kind: game, msgId: m.id);
        return Text(
          plain.isEmpty ? 'Сообщение' : plain,
          style: TextStyle(color: me ? Colors.white : themeCtrl.text),
        );
    }
  }

  Widget _buildChannelImage(ChatMessage m, bool me) {
    final url = normalizeMediaUrl(m.fileUrl ?? '');
    if (url.isEmpty) {
      return Text(m.content.isEmpty ? 'медиа' : sanitizeChatText(m.content),
          style: TextStyle(color: me ? Colors.white : themeCtrl.text));
    }
    final w = m.type == 'sticker' ? 120.0 : 240.0;
    final isGif = m.type == 'gif';
    Widget media;
    if (url.startsWith('data:image/svg') ||
        url.contains('data:image/svg+xml')) {
      media = Container(
        width: w,
        height: w * 0.7,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.black12,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.image_outlined,
            size: 40, color: me ? Colors.white54 : themeCtrl.muted),
      );
    } else if (url.startsWith('data:image')) {
      try {
        final comma = url.indexOf(',');
        if (comma < 0) throw Exception('bad data uri');
        final payload = url.substring(comma + 1);
        final meta = url.substring(0, comma).toLowerCase();
        final bytes = meta.contains(';base64')
            ? base64Decode(payload)
            : Uint8List.fromList(payload.codeUnits);
        media = ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.memory(
            bytes,
            width: w,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) => _channelMediaError(url, me),
          ),
        );
      } catch (_) {
        media = _channelMediaError(url, me);
      }
    } else {
      media = ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: _DlImage(
          url: url,
          width: w,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _channelMediaError(url, me),
        ),
      );
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        media,
        if (isGif)
          Positioned(
            top: 8,
            left: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text('GIF',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700)),
            ),
          ),
        if (m.timeLabel.isNotEmpty)
          Positioned(
            right: 6,
            bottom: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                m.timeLabel,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w500),
              ),
            ),
          ),
      ],
    );
  }

  Widget _channelMediaError(String url, bool me) {
    final short = url.length > 40 ? '${url.substring(0, 40)}…' : url;
    return Container(
      width: 180,
      height: 100,
      color: Colors.black26,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Text(
        'Медиа недоступно\n$short',
        textAlign: TextAlign.center,
        style: TextStyle(
            fontSize: 11, color: me ? Colors.white70 : themeCtrl.muted),
      ),
    );
  }

  Widget _buildChannelFile(ChatMessage m, bool me) {
    final name = m.content.isNotEmpty ? sanitizeChatText(m.content) : 'Файл';
    final url = (m.fileUrl ?? '').trim();
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: me
                ? Colors.white.withValues(alpha: 0.2)
                : SLineColors.accentA.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(Icons.insert_drive_file_rounded,
              color: me ? Colors.white : SLineColors.accentA),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: me ? Colors.white : themeCtrl.text)),
              Text(url.isEmpty ? 'Файл' : 'Нажмите, чтобы открыть',
                  style: TextStyle(
                      fontSize: 11,
                      color: me ? Colors.white70 : themeCtrl.muted)),
            ],
          ),
        ),
      ],
    );
    if (url.isEmpty) return row;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _openFileUrl(url),
      child: row,
    );
  }

  Future<void> _openFileUrl(String url) async {
    try {
      var target = normalizeMediaUrl(url);
      if (B2Storage.isB2Url(target)) {
        target = await B2Storage.resolveDownloadUrl(target);
      }
      final u = Uri.parse(target);
      if (await canLaunchUrl(u)) {
        await launchUrl(u, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
  }

  Widget _buildChannelVoice(ChatMessage m, bool me) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: me
                ? Colors.white.withValues(alpha: 0.95)
                : SLineColors.accentA,
          ),
          child: Icon(Icons.mic_rounded,
              color: me ? SLineColors.accentA : Colors.white, size: 22),
        ),
        const SizedBox(width: 10),
        Text('Голосовое сообщение',
            style: TextStyle(
                fontWeight: FontWeight.w600,
                color: me ? Colors.white : themeCtrl.text)),
      ],
    );
  }

  Widget _buildChannelGift(ChatMessage m, bool me) {
    final info = m.gift ??
        const GiftInfo(
          giftId: 'legacy',
          emoji: '🎁',
          title: 'Подарок',
          cost: 0,
          collectible: false,
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      decoration: BoxDecoration(
        color: themeCtrl.light
            ? Colors.white.withValues(alpha: 0.55)
            : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: info.collectible
              ? SLineColors.accentA.withValues(alpha: 0.65)
              : (themeCtrl.light
                  ? Colors.black.withValues(alpha: 0.06)
                  : Colors.white.withValues(alpha: 0.1)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(info.emoji, style: const TextStyle(fontSize: 64)),
          const SizedBox(height: 6),
          Text(info.title,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: themeCtrl.text)),
          const SizedBox(height: 2),
          Text('Подарок',
              style: TextStyle(fontSize: 11, color: themeCtrl.muted)),
        ],
      ),
    );
  }

  Widget _buildChannelLocation(ChatMessage m, bool me) {
    Map<String, dynamic> loc = {};
    try {
      final decoded = jsonDecode(m.content);
      if (decoded is Map) loc = Map<String, dynamic>.from(decoded);
    } catch (_) {}
    final url = (loc['url'] ?? m.fileUrl ?? '').toString();
    final label = (loc['label'] ?? 'Геопозиция').toString();
    final lat = loc['lat'];
    final lng = loc['lng'];
    return InkWell(
      onTap: () async {
        if (url.isEmpty) return;
        try {
          final u = Uri.parse(url);
          if (await canLaunchUrl(u)) {
            await launchUrl(u, mode: LaunchMode.externalApplication);
          }
        } catch (_) {}
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 220,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.black12,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.location_on,
                  color: me ? Colors.white : SLineColors.accentA, size: 22),
              const SizedBox(width: 6),
              Expanded(
                child: Text(label,
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: me ? Colors.white : themeCtrl.text)),
              ),
            ]),
            if (lat != null && lng != null) ...[
              const SizedBox(height: 4),
              Text('$lat, $lng',
                  style: TextStyle(
                      fontSize: 11,
                      color: me ? Colors.white70 : themeCtrl.muted)),
            ],
            const SizedBox(height: 6),
            Text('Открыть в картах',
                style: TextStyle(
                    fontSize: 12,
                    color: me ? Colors.white70 : SLineColors.accentA)),
          ],
        ),
      ),
    );
  }

  Widget _buildChannelPoll(ChatMessage m, bool me) {
    Map<String, dynamic> poll = {};
    try {
      final decoded = jsonDecode(m.content);
      if (decoded is Map) poll = Map<String, dynamic>.from(decoded);
    } catch (_) {}
    final q = (poll['q'] ?? '').toString();
    final opts = (poll['opts'] as List?) ?? const [];
    var total = 0;
    for (final o in opts) {
      if (o is Map) {
        final v = o['votes'];
        if (v is List) total += v.length;
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(q,
            style: TextStyle(
                fontWeight: FontWeight.w700,
                color: me ? Colors.white : themeCtrl.text)),
        const SizedBox(height: 8),
        for (var i = 0; i < opts.length; i++)
          if (opts[i] is Map)
            Builder(builder: (_) {
              final o = Map<String, dynamic>.from(opts[i] as Map);
              final votes = (o['votes'] is List)
                  ? (o['votes'] as List).map((e) => e.toString()).toList()
                  : <String>[];
              final pct = total == 0 ? 0.0 : (votes.length / total * 100);
              final mine = votes.contains(widget.user.uid);
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  width: 220,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: me ? Colors.white38 : themeCtrl.line),
                  ),
                  child: Stack(children: [
                    Positioned.fill(
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: (pct / 100).clamp(0.0, 1.0),
                        child: Container(
                          decoration: BoxDecoration(
                            color: me
                                ? Colors.white24
                                : SLineColors.accentA.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${o['t']}${mine ? ' ✓' : ''}',
                            style: TextStyle(
                                fontSize: 13,
                                color: me ? Colors.white : themeCtrl.text),
                          ),
                        ),
                        Text('${pct.round()}%',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: me ? Colors.white70 : themeCtrl.muted)),
                      ],
                    ),
                  ]),
                ),
              );
            }),
      ],
    );
  }

  Widget _buildBottomBar() {
    if (!_memberReady) return const SizedBox.shrink();
    if (!subscribed) return _buildSubscribeBar();
    if (widget.isAdmin) return _buildComposerBar();
    return _buildMuteBar();
  }

  Widget _bottomBarShell(Widget child) {
    return Container(
      decoration: BoxDecoration(
        color: (themeCtrl.light ? Colors.white : const Color(0xFF17212B))
            .withValues(alpha: themeCtrl.light ? 0.94 : 0.96),
        border: Border(top: BorderSide(color: themeCtrl.line, width: 0.7)),
      ),
      child: SafeArea(top: false, child: child),
    );
  }

  Widget _buildSubscribeBar() {
    return _bottomBarShell(
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: SizedBox(
          width: double.infinity,
          height: 46,
          child: FilledButton.icon(
            onPressed: _subscribe,
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('Подписаться',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
            style: FilledButton.styleFrom(
              backgroundColor: SLineColors.accentA,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildComposerBar() {
    return _bottomBarShell(
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                decoration: BoxDecoration(
                  color: themeCtrl.input,
                  borderRadius: BorderRadius.circular(21),
                  border: Border.all(color: themeCtrl.line, width: 0.7),
                ),
                child: TextField(
                  controller: msgCtrl,
                  cursorColor: SLineColors.accentA,
                  style: TextStyle(color: themeCtrl.text, fontSize: 16),
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) async {
                    await _send();
                  },
                  decoration: InputDecoration(
                    hintText: 'Сообщение в канал',
                    hintStyle: TextStyle(color: themeCtrl.muted),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    contentPadding:
                        const EdgeInsets.fromLTRB(16, 11, 12, 11),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: msgCtrl,
              builder: (_, v, __) {
                final has = v.text.trim().isNotEmpty;
                return Material(
                  color: has ? SLineColors.accentA : themeCtrl.input,
                  shape: CircleBorder(
                    side: has
                        ? BorderSide.none
                        : BorderSide(color: themeCtrl.line, width: 0.7),
                  ),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: (has && !sending) ? _send : null,
                    child: SizedBox(
                      width: 42,
                      height: 42,
                      child: sending
                          ? const Padding(
                              padding: EdgeInsets.all(11),
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : Icon(Icons.send_rounded,
                              color: has ? Colors.white : themeCtrl.muted,
                              size: 20),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMuteBar() {
    return _bottomBarShell(
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Material(
          color: themeCtrl.input,
          borderRadius: BorderRadius.circular(23),
          child: InkWell(
            borderRadius: BorderRadius.circular(23),
            onTap: _toggleMute,
            child: Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(23),
                border: Border.all(color: themeCtrl.line, width: 0.7),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    muted
                        ? Icons.notifications_active_rounded
                        : Icons.notifications_off_rounded,
                    size: 20,
                    color: SLineColors.accentA,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    muted ? 'Включить звук' : 'Отключить звук',
                    style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: themeCtrl.text),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ChannelInfoPage extends StatelessWidget {
  final String channelId;
  final String? chatKey;
  final String name;
  final String? avatarUrl;
  final String description;
  final bool isPublic;
  final String slug;
  final bool isAdmin;
  final User? user;
  const ChannelInfoPage({
    super.key,
    required this.channelId,
    this.chatKey,
    required this.name,
    this.avatarUrl,
    this.description = '',
    this.isPublic = true,
    this.slug = '',
    this.isAdmin = false,
    this.user,
  });
  @override
  Widget build(BuildContext context) {
    final k = (chatKey ?? '').trim();
    return GroupChannelInfoPage(
      user: user,
      chatKey: k.isNotEmpty ? k : 'c_$channelId',
      entityId: channelId,
      name: name,
      avatarUrl: avatarUrl,
      description: description,
      isPublic: isPublic,
      slug: slug,
      isAdmin: isAdmin,
      isChannel: true,
    );
  }
}

/// Карточка группы / канала в стиле TG (без «В контакты»)
class GroupChannelInfoPage extends StatefulWidget {
  final User? user;
  final String chatKey;
  final String entityId;
  final String name;
  final String? avatarUrl;
  final String description;
  final bool isPublic;
  final String slug;
  final bool isAdmin;
  final bool isChannel;
  const GroupChannelInfoPage({
    super.key,
    this.user,
    required this.chatKey,
    required this.entityId,
    required this.name,
    this.avatarUrl,
    this.description = '',
    this.isPublic = true,
    this.slug = '',
    this.isAdmin = false,
    this.isChannel = false,
  });
  @override
  State<GroupChannelInfoPage> createState() => _GroupChannelInfoPageState();
}

class _GroupChannelInfoPageState extends State<GroupChannelInfoPage> {
  List<Profile> members = [];
  int memberCount = 0;
  bool loading = true;
  String? adminId;
  String? ownerId;
  String link = '';
  bool _isChannel = false;
  bool _isOwner = false;
  bool _isMeAdmin = false;
  bool _isPublic = true;
  String _entityId = '';
  String _root = '';
  String _name = '';
  String? _avatar;
  String _description = '';
  String _slug = '';

  @override
  void initState() {
    super.initState();
    _isChannel = widget.isChannel;
    _name = widget.name;
    _avatar = widget.avatarUrl;
    _description = widget.description;
    _slug = widget.slug;
    _isPublic = widget.isPublic;
    _entityId = widget.entityId;
    _isMeAdmin = widget.isAdmin;
    _load();
  }

  Future<void> _load() async {
    setState(() => loading = true);
    try {
      final uid = widget.user?.uid;
      final info = await slResolveEntity(widget.chatKey,
          entityIdHint: widget.entityId);
      final entityId =
          (info != null && info.id.isNotEmpty) ? info.id : widget.entityId;
      final isChannel = info?.isChannel ?? widget.isChannel;
      final name = (info?.name ?? widget.name);
      final avatar = info?.avatarUrl ?? widget.avatarUrl;
      final desc = (info?.description.isNotEmpty == true)
          ? info!.description
          : widget.description;
      final slug = (info?.slug.isNotEmpty == true) ? info!.slug : widget.slug;
      final pub = info?.isPublic ?? widget.isPublic;
      final owner = info?.ownerId ?? '';
      final adm = info?.adminId ?? '';
      final ownerUid = owner.isNotEmpty ? owner : adm;
      final adminUid = adm.isNotEmpty ? adm : owner;
      var isOwner = uid != null && ownerUid.isNotEmpty && ownerUid == uid;
      var isAdmin = widget.isAdmin ||
          (uid != null &&
              ((ownerUid.isNotEmpty && ownerUid == uid) ||
                  (adminUid.isNotEmpty && adminUid == uid)));
      if (uid != null) {
        try {
          final coll = isChannel ? 'channel_members' : 'group_members';
          final ms = await FirebaseDatabase.instance
              .ref('$coll/$entityId/$uid')
              .get()
              .timeout(const Duration(seconds: 6));
          if (ms.exists) {
            final role = ms.value is Map
                ? ((ms.value as Map)['role']?.toString() ?? '')
                : '';
            if (role == 'admin') isAdmin = true;
            if (role == 'owner') {
              isAdmin = true;
              isOwner = true;
            }
          }
        } catch (_) {}
      }
      final newLink = slug.isNotEmpty
          ? 'https://sline-chat.web.app/@$slug'
          : 'https://sline-chat.web.app/join/$entityId';

      // Подписчики канала видны только владельцу канала (требование).
      final canSeeMembers = !isChannel || isOwner;
      final list = <Profile>[];
      if (canSeeMembers) {
        try {
          final coll = isChannel ? 'channel_members' : 'group_members';
          final ms = await FirebaseDatabase.instance
              .ref('$coll/$entityId')
              .get()
              .timeout(const Duration(seconds: 10));
          if (ms.exists && ms.value is Map) {
            for (final e in (ms.value as Map).entries) {
              if (e.value == false) continue;
              final p = await loadProfile(e.key.toString());
              if (p != null) list.add(p);
            }
          }
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _isChannel = isChannel;
        _isOwner = isOwner;
        _isMeAdmin = isAdmin;
        _isPublic = pub;
        _entityId = entityId;
        _root = info?.root ?? (isChannel ? 'channels' : 'groups');
        _name = name;
        _avatar = avatar;
        _description = desc;
        _slug = slug;
        ownerId = ownerUid.isNotEmpty ? ownerUid : null;
        adminId = adminUid.isNotEmpty ? adminUid : null;
        link = newLink;
        members = list;
        memberCount = list.length;
        loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _copyLink() async {
    if (link.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ссылка скопирована')));
    }
  }

  Future<void> _leave() async {
    final uid = widget.user?.uid;
    if (uid == null) return;
    final label = _isChannel ? 'канал' : 'группу';
    final ok = await showModalBottomSheet<bool>(
          context: context,
          backgroundColor: Colors.transparent,
          builder: (ctx) {
            final isLight = themeCtrl.light;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: isLight
                            ? Colors.white
                            : themeCtrl.panel,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
                            child: Text(
                              'Выйти из $label?',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14,
                                color: isLight
                                    ? Colors.black54
                                    : Colors.white70,
                              ),
                            ),
                          ),
                          Divider(
                              height: 1,
                              color: isLight
                                  ? Colors.black12
                                  : Colors.white12),
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: TextButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text(
                                'Выйти',
                                style: TextStyle(
                                  color: Color(0xFFFF3B30),
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      height: 52,
                      decoration: BoxDecoration(
                        color: isLight
                            ? Colors.white
                            : themeCtrl.panel,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(
                          'Отменить',
                          style: TextStyle(
                            color: SLineColors.accentA,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ) ??
        false;
    if (!ok) return;
    try {
      final eid = _entityId.isNotEmpty ? _entityId : widget.entityId;
      if (_isChannel) {
        await FirebaseDatabase.instance
            .ref('channel_members/$eid/$uid')
            .remove();
      } else {
        await FirebaseDatabase.instance
            .ref('group_members/$eid/$uid')
            .remove();
      }
      await FirebaseDatabase.instance
          .ref('user_chat_index/$uid/${widget.chatKey}')
          .remove();
      if (mounted) {
        Navigator.of(context).popUntil((r) => r.isFirst);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }


  Future<void> _openChannelBoosts(BuildContext context) async {
    final u = widget.user;
    if (u == null) return;
    final id = _entityId.isNotEmpty ? _entityId : widget.entityId;
    final root = _root.isNotEmpty ? _root : 'channels';

    Future<int> ensureBoosts() async {
      final ref = FirebaseDatabase.instance.ref('tables/profiles/${u.uid}/boosts_left');
      final s = await ref.get();
      if (s.exists && s.value != null) {
        return (s.value as num).toInt().clamp(0, 999);
      }
      await ref.set(3);
      return 3;
    }

    var left = await ensureBoosts();
    final bref = FirebaseDatabase.instance.ref('channel_boosts/$id');
    final bs = await bref.get();
    var total = 0;
    Map byUser = {};
    if (bs.exists && bs.value is Map) {
      final m = Map<String, dynamic>.from(bs.value as Map);
      total = (m['total'] as num?)?.toInt() ?? 0;
      byUser = Map<String, dynamic>.from(m['by_user'] as Map? ?? {});
    }
    int levelOf(int tot) {
      if (tot >= 5) return 2;
      if (tot >= 1) return 1;
      return 0;
    }

    if (!context.mounted) return;
    await showModalBottomSheet(
      context: context,
      backgroundColor: themeCtrl.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx, setSt) {
          final lv = levelOf(total);
          return Padding(
            padding: EdgeInsets.fromLTRB(
                16, 16, 16, 16 + MediaQuery.of(ctx).padding.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Голоса канала',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: themeCtrl.text)),
                const SizedBox(height: 6),
                Text('Всего бустов: $total · у вас: $left',
                    style: TextStyle(color: themeCtrl.muted, fontSize: 13)),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  Chip(
                      label: const Text('Ур.1 · обложки'),
                      backgroundColor: lv >= 1
                          ? SLineColors.accentA.withValues(alpha: 0.25)
                          : null),
                  Chip(
                      label: const Text('Ур.2 · галерея + ★'),
                      backgroundColor: lv >= 2
                          ? SLineColors.accentA.withValues(alpha: 0.25)
                          : null),
                ]),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: left < 1
                      ? null
                      : () async {
                          final pref = FirebaseDatabase.instance
                              .ref('tables/profiles/${u.uid}/boosts_left');
                          final curS = await pref.get();
                          var cur = curS.exists ? (curS.value as num).toInt() : 3;
                          if (cur < 1) return;
                          await pref.set(cur - 1);
                          total += 1;
                          byUser[u.uid] =
                              ((byUser[u.uid] as num?)?.toInt() ?? 0) + 1;
                          await bref.set({
                            'total': total,
                            'by_user': byUser,
                            'updated_at': DateTime.now().millisecondsSinceEpoch,
                          });
                          final lv2 = levelOf(total);
                          await FirebaseDatabase.instance
                              .ref('$root/$id/boost_level')
                              .set(lv2);
                          await FirebaseDatabase.instance
                              .ref('$root/$id/boost_total')
                              .set(total);
                          if (lv2 >= 2) {
                            await FirebaseDatabase.instance
                                .ref('$root/$id/boost_badge')
                                .set(true);
                          }
                          left = cur - 1;
                          setSt(() {});
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Буст отдан! Уровень $lv2')),
                            );
                          }
                        },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: SLineColors.accentA,
                      foregroundColor: Colors.white),
                  child: const Text('Отдать 1 голос'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: levelOf(total) < 1
                      ? null
                      : () async {
                          final covers = [
                            'https://images.unsplash.com/photo-1579546929518-9e396f3cc809?w=800&q=80',
                            'https://images.unsplash.com/photo-1557683316-973673baf926?w=800&q=80',
                            'https://images.unsplash.com/photo-1618005182384-a83a8bd57fbe?w=800&q=80',
                            'https://images.unsplash.com/photo-1558591710-4b4a1ae0f04d?w=800&q=80',
                          ];
                          final pick = await showModalBottomSheet<String>(
                            context: context,
                            backgroundColor: themeCtrl.panel,
                            builder: (c2) => GridView.count(
                              crossAxisCount: 2,
                              shrinkWrap: true,
                              padding: const EdgeInsets.all(12),
                              mainAxisSpacing: 8,
                              crossAxisSpacing: 8,
                              children: covers
                                  .map((url) => GestureDetector(
                                        onTap: () => Navigator.pop(c2, url),
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: Image.network(url,
                                              fit: BoxFit.cover),
                                        ),
                                      ))
                                  .toList(),
                            ),
                          );
                          if (pick != null) {
                            await FirebaseDatabase.instance
                                .ref('$root/$id')
                                .update({
                              'cover_url': pick,
                              'avatar_url': pick,
                              'photo_url': pick,
                            });
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text('Обложка обновлена')),
                              );
                            }
                          }
                        },
                  child: const Text('Сменить обложку (готовые)'),
                ),
              ],
            ),
          );
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isChannel = _isChannel;
    final title = isChannel ? 'Канал' : 'Группа';
    final typeLabel = isChannel
        ? (_isPublic ? 'Публичный канал' : 'Приватный канал')
        : (_isPublic ? 'Публичная группа' : 'Приватная группа');
    final isMeAdmin = _isMeAdmin ||
        widget.isAdmin ||
        (adminId != null && adminId == widget.user?.uid);
    final canSeeMembers = !isChannel || _isOwner;

    return Scaffold(
      backgroundColor: themeCtrl.bg,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 160,
            pinned: true,
            backgroundColor: themeCtrl.panel,
            flexibleSpace: FlexibleSpaceBar(
              background: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      SLineColors.accentB.withValues(alpha: 0.95),
                      SLineColors.accentA.withValues(alpha: 0.8),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Column(
              children: [
                const SizedBox(height: 16),
                Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: themeCtrl.bg, width: 4),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: _Avatar(
                    name: _name,
                    color: SLineColors.accentB,
                    url: _avatar,
                    size: 104,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _name,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: themeCtrl.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  typeLabel,
                  style: TextStyle(fontSize: 14, color: themeCtrl.muted),
                ),
                if (_slug.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '@$_slug',
                      style: TextStyle(
                        fontSize: 14,
                        color: SLineColors.accentA,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                // Бусты / голоса канала
                if (isChannel)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => _openChannelBoosts(context),
                        icon: const Icon(Icons.rocket_launch_outlined),
                        label: const Text('Голоса'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: SLineColors.accentA,
                          side: BorderSide(color: SLineColors.accentA.withValues(alpha: 0.5)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (isChannel) const SizedBox(height: 12),
                // Действия: ссылка / выйти (без «В контакты»)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: _ProfileActionChip(
                          icon: Icons.link_rounded,
                          label: 'Ссылка',
                          onTap: _copyLink,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ProfileActionChip(
                          icon: Icons.notifications_outlined,
                          label: 'Увед.',
                          onTap: () {},
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ProfileActionChip(
                          icon: Icons.exit_to_app_rounded,
                          label: 'Выйти',
                          onTap: _leave,
                        ),
                      ),
                    ],
                  ),
                ),
                // Описание
                if (_description.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: themeCtrl.panel,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: themeCtrl.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Описание',
                            style: TextStyle(
                              fontSize: 12,
                              color: themeCtrl.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _description,
                            style: TextStyle(
                              fontSize: 15,
                              color: themeCtrl.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // Ссылка
                if (link.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: InkWell(
                      onTap: _copyLink,
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: themeCtrl.panel,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: themeCtrl.line),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Ссылка-приглашение',
                              style: TextStyle(
                                fontSize: 12,
                                color: themeCtrl.muted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              link,
                              style: TextStyle(
                                fontSize: 13,
                                color: SLineColors.accentA,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                // Участники / подписчики
                // (подписчики канала видны только владельцу канала)
                if (canSeeMembers) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                    child: Row(
                      children: [
                        Text(
                          isChannel ? 'Подписчики' : 'Участники',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: themeCtrl.text,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '$memberCount',
                          style: TextStyle(
                            fontSize: 14,
                            color: themeCtrl.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (loading)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (members.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Пока никого нет',
                        style: TextStyle(color: themeCtrl.muted),
                      ),
                    )
                  else
                    ...members.map((m) {
                      final isAdm =
                          m.id == adminId || m.id == ownerId;
                      return ListTile(
                        leading: _Avatar(
                          name: m.displayName,
                          color: m.colorValue,
                          url: m.avatarUrl,
                          size: 44,
                        ),
                        title: Text(m.displayName),
                        subtitle: Text(
                          isAdm
                              ? 'админ'
                              : (m.username.isNotEmpty
                                  ? '@${m.username}'
                                  : ''),
                          style: TextStyle(
                            color: isAdm
                                ? SLineColors.accentA
                                : themeCtrl.muted,
                            fontSize: 13,
                          ),
                        ),
                        onTap: () {
                          if (widget.user == null) return;
                          Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ProfilePage(
                              user: widget.user!,
                              profile: m,
                              isMe: m.id == widget.user!.uid,
                            ),
                          ));
                        },
                      );
                    }),
                ],
                if (isMeAdmin)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                    child: Text(
                      'Вы администратор этого $title',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: themeCtrl.muted,
                      ),
                    ),
                  ),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ],
      ),
    );
  }
}




// ── Звонки отключены (без Agora / signaling API) ─────────────
class IncomingCallScreen extends StatelessWidget {
  final String callId;
  final User user;
  final Profile peer;
  final bool audioOnly;
  const IncomingCallScreen({
    super.key,
    required this.callId,
    required this.user,
    required this.peer,
    required this.audioOnly,
  });
  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('Звонки отключены')));
  }
}

class InAppCallScreen extends StatelessWidget {
  final String callId;
  final User user;
  final Profile peer;
  final bool audioOnly;
  final bool isCaller;
  const InAppCallScreen({
    super.key,
    required this.callId,
    required this.user,
    required this.peer,
    required this.audioOnly,
    required this.isCaller,
  });
  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('Звонки отключены')));
  }
}

class InAppGalleryPicker extends StatefulWidget {
  final RequestType requestType;
  const InAppGalleryPicker({super.key, this.requestType = RequestType.image});
  @override
  State<InAppGalleryPicker> createState() => _InAppGalleryPickerState();
}

class _InAppGalleryPickerState extends State<InAppGalleryPicker> {
  List<AssetEntity> assets = [];
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final perm = await PhotoManager.requestPermissionExtend();
      if (!perm.isAuth && !perm.hasAccess) {
        setState(() {
          loading = false;
          error = 'Нет доступа к галерее';
        });
        return;
      }
      final filter = FilterOptionGroup(
        orders: [
          const OrderOption(type: OrderOptionType.createDate, asc: false),
        ],
      );
      final paths = await PhotoManager.getAssetPathList(
        type: widget.requestType,
        onlyAll: true,
        filterOption: filter,
      );
      if (paths.isEmpty) {
        setState(() {
          loading = false;
          assets = [];
        });
        return;
      }
      List<AssetEntity> list = [];
      try {
        list = await paths.first.getAssetListRange(start: 0, end: 120);
      } catch (_) {
        try {
          list = await paths.first.getAssetListPaged(page: 0, size: 60);
        } catch (e2) {
          if (mounted) {
            setState(() {
              loading = false;
              error = null;
              assets = [];
            });
          }
          return;
        }
      }
      if (mounted) {
        setState(() {
          assets = list;
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = null;
          assets = [];
        });
      }
    }
  }

  Future<void> _pick(AssetEntity a) async {
    final f = await a.file;
    if (f == null) return;
    if (mounted) Navigator.pop(context, f.path);
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height * 0.72;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          height: h,
          color: themeCtrl.light
              ? Colors.white.withValues(alpha: 0.92)
              : const Color(0xFF12181F).withValues(alpha: 0.95),
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: themeCtrl.muted.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    Text(
                      widget.requestType == RequestType.video
                          ? 'Видео'
                          : 'Галерея',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: themeCtrl.text),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Закрыть'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: loading
                    ? const Center(child: CircularProgressIndicator())
                    : error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(error!,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: themeCtrl.muted)),
                                  const SizedBox(height: 12),
                                  TextButton(
                                    onPressed: () =>
                                        PhotoManager.openSetting(),
                                    child: const Text('Открыть настройки'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : assets.isEmpty
                            ? Center(
                                child: Text('Пусто',
                                    style: TextStyle(color: themeCtrl.muted)))
                            : GridView.builder(
                                padding: const EdgeInsets.all(6),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  crossAxisSpacing: 4,
                                  mainAxisSpacing: 4,
                                ),
                                itemCount: assets.length,
                                itemBuilder: (_, i) {
                                  final a = assets[i];
                                  return FutureBuilder<Uint8List?>(
                                    future: a.thumbnailDataWithSize(
                                        const ThumbnailSize(300, 300)),
                                    builder: (_, s) {
                                      return GestureDetector(
                                        onTap: () => _pick(a),
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: s.data != null
                                              ? Image.memory(s.data!,
                                                  fit: BoxFit.cover)
                                              : Container(
                                                  color: themeCtrl.input),
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _ChatDoodlePainter extends CustomPainter {
  final Color base;
  final bool light;
  _ChatDoodlePainter({required this.base, required this.light});

  @override
  void paint(Canvas canvas, Size size) {
    // Тёмная тема — почти чёрный фон с тонкими светлыми контурами (как TG dark)
    final bg = light ? base : const Color(0xFF0E0E0E);
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final paint = Paint()
      ..color = light
          ? Colors.black.withValues(alpha: 0.08)
          : const Color(0xFF3A3A3A).withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = light ? 1.1 : 1.0;
    const step = 48.0;
    for (double y = 8; y < size.height; y += step) {
      for (double x = 8; x < size.width; x += step) {
        final i = ((x / step).floor() * 7 + (y / step).floor() * 3) % 10;
        final o = Offset(x + ((y / step).floor() % 2) * 8, y);
        switch (i) {
          case 0: // cake
            canvas.drawRRect(
                RRect.fromRectAndRadius(
                    Rect.fromCenter(center: o, width: 12, height: 10),
                    const Radius.circular(2)),
                paint);
            canvas.drawLine(o.translate(-3, -7), o.translate(-3, -3), paint);
            canvas.drawLine(o.translate(3, -7), o.translate(3, -3), paint);
            break;
          case 1: // house
            final path = Path()
              ..moveTo(o.dx, o.dy - 7)
              ..lineTo(o.dx + 7, o.dy)
              ..lineTo(o.dx + 7, o.dy + 6)
              ..lineTo(o.dx - 7, o.dy + 6)
              ..lineTo(o.dx - 7, o.dy)
              ..close();
            canvas.drawPath(path, paint);
            break;
          case 2: // star
            canvas.drawCircle(o, 2, paint);
            canvas.drawLine(o.translate(0, -6), o.translate(0, 6), paint);
            canvas.drawLine(o.translate(-6, 0), o.translate(6, 0), paint);
            break;
          case 3: // gift
            canvas.drawRect(
                Rect.fromCenter(center: o, width: 12, height: 10), paint);
            canvas.drawLine(o.translate(0, -5), o.translate(0, 5), paint);
            canvas.drawLine(o.translate(-6, -1), o.translate(6, -1), paint);
            break;
          case 4: // heart-ish
            canvas.drawOval(
                Rect.fromCenter(center: o.translate(-3, -1), width: 6, height: 6),
                paint);
            canvas.drawOval(
                Rect.fromCenter(center: o.translate(3, -1), width: 6, height: 6),
                paint);
            break;
          case 5: // cupcake
            canvas.drawOval(
                Rect.fromCenter(center: o.translate(0, -3), width: 10, height: 6),
                paint);
            canvas.drawRRect(
                RRect.fromRectAndRadius(
                    Rect.fromCenter(center: o.translate(0, 3), width: 12, height: 6),
                    const Radius.circular(2)),
                paint);
            break;
          case 6: // pizza
            final p2 = Path()
              ..moveTo(o.dx, o.dy - 7)
              ..lineTo(o.dx + 7, o.dy + 5)
              ..lineTo(o.dx - 7, o.dy + 5)
              ..close();
            canvas.drawPath(p2, paint);
            break;
          case 7: // ice cream
            canvas.drawCircle(o.translate(0, -3), 5, paint);
            final cone = Path()
              ..moveTo(o.dx - 4, o.dy)
              ..lineTo(o.dx + 4, o.dy)
              ..lineTo(o.dx, o.dy + 8)
              ..close();
            canvas.drawPath(cone, paint);
            break;
          case 8: // balloon
            canvas.drawOval(
                Rect.fromCenter(center: o.translate(0, -3), width: 10, height: 12),
                paint);
            canvas.drawLine(o.translate(0, 3), o.translate(0, 8), paint);
            break;
          default: // book
            canvas.drawRRect(
                RRect.fromRectAndRadius(
                    Rect.fromCenter(center: o, width: 10, height: 12),
                    const Radius.circular(1)),
                paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ChatDoodlePainter old) =>
      old.base != base || old.light != light;
}



// ── «Начать общение» как в TG ────────────────────────────────
class StartChatPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  /// Планшет: выбрать чат/сущность в правой панели вместо полного экрана.
  final void Function(Profile p)? onTabletOpenDm;
  final void Function(SlEntityInfo info)? onTabletPickEntity;
  const StartChatPage(
      {super.key,
      required this.user,
      this.myProfile,
      this.onTabletOpenDm,
      this.onTabletPickEntity});
  @override
  State<StartChatPage> createState() => _StartChatPageState();
}

class _StartChatPageState extends State<StartChatPage> {
  final qCtrl = TextEditingController();
  List<Profile> recent = [];
  List<Profile> found = [];
  bool searching = false;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    try {
      final snap = await FirebaseDatabase.instance
          .ref('my_contacts/${widget.user.uid}')
          .get();
      final list = <Profile>[];
      if (snap.exists && snap.value is Map) {
        for (final id in (snap.value as Map).keys) {
          final p = await loadProfile(id.toString());
          if (p != null) list.add(p);
        }
      }
      if (mounted) setState(() => recent = list);
    } catch (_) {}
  }

  Future<void> _search(String q) async {
    q = q.trim().toLowerCase();
    if (q.isEmpty) {
      setState(() {
        found = [];
        searching = false;
      });
      return;
    }
    setState(() => searching = true);
    try {
      final snap =
          await FirebaseDatabase.instance.ref('tables/profiles').get();
      final list = <Profile>[];
      if (snap.exists && snap.value is Map) {
        for (final e in (snap.value as Map).entries) {
          if (e.value is! Map) continue;
          final p = Profile.fromMap(
              e.key.toString(), Map<String, dynamic>.from(e.value as Map));
          final hay =
              '${p.displayName} ${p.username} ${p.email ?? ''}'.toLowerCase();
          if (hay.contains(q) || '@${p.username}'.contains(q)) {
            list.add(p);
          }
        }
      }
      if (mounted) {
        setState(() {
          found = list;
          searching = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => searching = false);
    }
  }

  void _open(Profile p) {
    if (widget.onTabletOpenDm != null) {
      Navigator.of(context).pop();
      widget.onTabletOpenDm!(p);
      return;
    }
    final key = dmPairKey(widget.user.uid, p.id);
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => ChatScreen(
        user: widget.user,
        peer: p,
        chatKey: key,
        myProfile: widget.myProfile,
      ),
    ));
  }

  Widget _action(IconData icon, String title, VoidCallback onTap) {
    return ListTile(
      leading: Icon(icon, color: SLineColors.accentA),
      title: Text(title,
          style: const TextStyle(
              color: SLineColors.accentA, fontWeight: FontWeight.w600)),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final showSearch = qCtrl.text.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Начать общение'),
        centerTitle: true,
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: qCtrl,
            onChanged: _search,
            decoration: InputDecoration(
              hintText: 'Имя, @username, email или @bot',
              filled: true,
              fillColor: themeCtrl.input,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              if (!showSearch) ...[
                _action(Icons.person_add_alt_1, 'Добавить контакт', () {
                  final tabletOpen = widget.onTabletOpenDm;
                  final tabletPick = widget.onTabletPickEntity;
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SearchPage(
                      user: widget.user,
                      myProfile: widget.myProfile,
                      onOpenChat: (p) async {
                        try {
                          await FirebaseDatabase.instance
                              .ref('my_contacts/${widget.user.uid}/${p.id}')
                              .set(true);
                        } catch (_) {}
                        if (!mounted) return;
                        if (tabletOpen != null) {
                          Navigator.of(context).pop(); // закрыть SearchPage
                          if (!mounted) return;
                          Navigator.of(context).pop(); // закрыть StartChatPage
                          tabletOpen(p);
                        } else {
                          _open(p);
                        }
                      },
                      onPickEntity: tabletPick != null
                          ? (info) {
                              Navigator.of(context).pop(); // закрыть SearchPage
                              if (!mounted) return;
                              Navigator.of(context).pop(); // закрыть StartChatPage
                              tabletPick(info);
                            }
                          : null,
                    ),
                  ));
                }),
                _action(Icons.group_add_outlined, 'Создать группу', () {
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => CreateGroupPage(
                        user: widget.user, myProfile: widget.myProfile),
                  ));
                }),
                _action(Icons.call_outlined, 'Создать групповой звонок', () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Групповые звонки — скоро')),
                  );
                }),
                _action(Icons.campaign_outlined, 'Создать канал', () {
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => CreateChannelPage(
                        user: widget.user, myProfile: widget.myProfile),
                  ));
                }),
                _action(Icons.android, 'Создать бота', () {
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => CreateBotPage(
                        user: widget.user, myProfile: widget.myProfile),
                  ));
                }),
                _action(Icons.search, 'Найти бота по @username', () {
                  FocusScope.of(context).requestFocus(FocusNode());
                  qCtrl.text = '@';
                  setState(() {});
                }),
                _action(Icons.phone_outlined, 'Найти по номеру', () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Поиск по номеру — введите в поле')),
                  );
                }),
                _action(Icons.email_outlined, 'Найти по email', () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Введите email в поле поиска')),
                  );
                }),
                _action(Icons.link, 'Пригласить по ссылке', () {
                  final link =
                      'https://sigli.gleeze.com/#/u/${widget.myProfile?.username ?? widget.user.uid}';
                  Clipboard.setData(ClipboardData(text: link));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Ссылка скопирована')),
                  );
                }),
                const Divider(),
              ],
              if (searching)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (showSearch)
                for (final p in found)
                  ListTile(
                    leading: _Avatar(
                        name: p.displayName,
                        color: p.colorValue,
                        url: p.avatarUrl),
                    title: Text(p.displayName),
                    subtitle: Text('@${p.username}'),
                    onTap: () => _open(p),
                  )
              else
                for (final p in recent)
                  ListTile(
                    leading: _Avatar(
                        name: p.displayName,
                        color: p.colorValue,
                        url: p.avatarUrl),
                    title: Text(p.displayName),
                    subtitle: Text('@${p.username}'),
                    onTap: () => _open(p),
                  ),
            ],
          ),
        ),
      ]),
    );
  }
}

// ── TG-style панель вложений ─────────────────────────────────
class _TgAttachPanel extends StatefulWidget {
  final VoidCallback onPhoto;
  final VoidCallback onVideo;
  final VoidCallback onFile;
  final VoidCallback onGif;
  final VoidCallback onSticker;
  final VoidCallback onPoll;
  final void Function(String giftId) onGiftId;
  final VoidCallback onLocation;
  final void Function(String path, bool isVideo) onPickAsset;
  final VoidCallback? onWallet;
  const _TgAttachPanel({
    required this.onPhoto,
    required this.onVideo,
    required this.onFile,
    required this.onGif,
    required this.onSticker,
    required this.onPoll,
    required this.onGiftId,
    required this.onLocation,
    required this.onPickAsset,
    this.onWallet,
  });
  @override
  State<_TgAttachPanel> createState() => _TgAttachPanelState();
}

class _TgAttachPanelState extends State<_TgAttachPanel> {
  int tab = 0; // 0 gallery 1 gift 2 file 3 location
  List<AssetEntity> assets = [];
  bool loading = true;
  int scoinBal = 0;

  @override
  void initState() {
    super.initState();
    _load();
    _loadScoin();
  }

  Future<void> _loadScoin() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await SCoin.ensureStarter(uid);
      final b = await SCoin.balance(uid);
      if (mounted) setState(() => scoinBal = b);
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final perm = await PhotoManager.requestPermissionExtend();
      if (!perm.isAuth && !perm.hasAccess) {
        setState(() => loading = false);
        return;
      }
      final filter = FilterOptionGroup(
        orders: [
          const OrderOption(type: OrderOptionType.createDate, asc: false),
        ],
      );
      final paths = await PhotoManager.getAssetPathList(
        type: RequestType.common,
        onlyAll: true,
        filterOption: filter,
      );
      if (paths.isEmpty) {
        setState(() => loading = false);
        return;
      }
      List<AssetEntity> list = [];
      try {
        list = await paths.first.getAssetListRange(start: 0, end: 80);
      } catch (_) {
        try {
          list = await paths.first.getAssetListPaged(page: 0, size: 40);
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          assets = list;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget _giftSectionTitle(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        child: Text(text.toUpperCase(),
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: themeCtrl.muted)),
      );

  Widget _giftGrid(List<GiftDef> items) => GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: items.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 4,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.86,
        ),
        itemBuilder: (_, i) {
          final g = items[i];
          final can = scoinBal >= g.cost;
          return InkWell(
            onTap: () => widget.onGiftId(g.id),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              decoration: BoxDecoration(
                color: themeCtrl.input,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: g.collectible
                        ? SLineColors.accentA.withValues(alpha: 0.5)
                        : themeCtrl.line),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(g.emoji, style: const TextStyle(fontSize: 28)),
                  const SizedBox(height: 2),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(g.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: themeCtrl.text)),
                  ),
                  Text('${g.cost} SCoin',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: can ? SLineColors.accentA : themeCtrl.muted)),
                ],
              ),
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height * 0.55;
    return Container(
      height: h,
      decoration: BoxDecoration(
        color: themeCtrl.panel,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(children: [
        const SizedBox(height: 8),
        Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: themeCtrl.muted.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Expanded(
          child: tab == 0
              ? (loading
                  ? const Center(child: CircularProgressIndicator())
                  : assets.isEmpty
                      ? Center(
                          child: TextButton.icon(
                            onPressed: () async {
                              try {
                                final x = await ImagePicker().pickImage(
                                    source: ImageSource.gallery);
                                if (x == null) return;
                                widget.onPickAsset(x.path, false);
                              } catch (_) {
                                widget.onPhoto();
                              }
                            },
                            icon: const Icon(Icons.photo_library),
                            label: const Text('Выбрать фото'),
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.all(4),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 2,
                            mainAxisSpacing: 2,
                          ),
                          itemCount: assets.length,
                          itemBuilder: (_, i) {
                            final a = assets[i];
                            return FutureBuilder<Uint8List?>(
                              future: a.thumbnailDataWithSize(
                                  const ThumbnailSize(280, 280)),
                              builder: (_, s) {
                                return GestureDetector(
                                  onTap: () async {
                                    final f = await a.file;
                                    if (f == null) return;
                                    widget.onPickAsset(
                                        f.path, a.type == AssetType.video);
                                  },
                                  child: Stack(fit: StackFit.expand, children: [
                                    if (s.data != null)
                                      Image.memory(s.data!, fit: BoxFit.cover)
                                    else
                                      Container(color: themeCtrl.input),
                                    if (a.type == AssetType.video)
                                      const Align(
                                        alignment: Alignment.bottomRight,
                                        child: Padding(
                                          padding: EdgeInsets.all(4),
                                          child: Icon(Icons.play_circle_fill,
                                              color: Colors.white, size: 20),
                                        ),
                                      ),
                                  ]),
                                );
                              },
                            );
                          },
                        ))
              : tab == 1
                  ? Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Row(
                            children: [
                              Text('Подарки',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                      color: themeCtrl.text)),
                              const Spacer(),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color: SLineColors.accentA
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text('$scoinBal SCoin',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13,
                                        color: SLineColors.accentA)),
                              ),
                              if (widget.onWallet != null) ...[
                                const SizedBox(width: 8),
                                IconButton(
                                  tooltip: 'Кошелёк',
                                  onPressed: widget.onWallet,
                                  icon: const Icon(
                                      Icons.account_balance_wallet_outlined,
                                      color: SLineColors.accentA),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                            children: [
                              _giftSectionTitle('Обычные'),
                              _giftGrid(SLineGifts.regular),
                              const SizedBox(height: 10),
                              _giftSectionTitle('Коллекционные'),
                              _giftGrid(SLineGifts.collectible),
                            ],
                          ),
                        ),
                      ],
                    )
                  : tab == 2
                      ? ListView(children: [
                          if (widget.onWallet != null)
                            ListTile(
                              leading: const Icon(Icons.account_balance_wallet,
                                  color: SLineColors.accentA),
                              title: const Text('Кошелёк'),
                              subtitle: const Text('Баланс SCoin и переводы'),
                              onTap: widget.onWallet,
                            ),
                          ListTile(
                            leading: const Icon(Icons.insert_drive_file),
                            title: const Text('Файл (APK, PDF, ZIP…)'),
                            onTap: widget.onFile,
                          ),
                          ListTile(
                            leading: const Icon(Icons.gif_box),
                            title: const Text('GIF'),
                            onTap: widget.onGif,
                          ),
                          ListTile(
                            leading: const Icon(Icons.emoji_emotions),
                            title: const Text('Стикеры'),
                            onTap: widget.onSticker,
                          ),
                          ListTile(
                            leading: const Icon(Icons.poll),
                            title: const Text('Опрос'),
                            onTap: widget.onPoll,
                          ),
                        ])
                      : ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            ListTile(
                              leading: const Icon(Icons.my_location,
                                  color: SLineColors.accentA),
                              title: const Text('Отправить мою геопозицию'),
                              subtitle: const Text('Текущее местоположение'),
                              onTap: widget.onLocation,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Будет отправлена точка на карте. Нужен доступ к геолокации.',
                              style: TextStyle(
                                  fontSize: 12, color: themeCtrl.muted),
                            ),
                          ],
                        ),
        ),
        SafeArea(
          top: false,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _tab(Icons.photo_library, 'Галерея', 0),
              _tab(Icons.card_giftcard, 'Подарок', 1),
              _tab(Icons.insert_drive_file, 'Файл', 2),
              _tab(Icons.location_on_outlined, 'Гео', 3),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _tab(IconData icon, String label, int i) {
    final on = tab == i;
    return InkWell(
      onTap: () => setState(() => tab = i),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                color: on ? SLineColors.accentA : themeCtrl.muted, size: 22),
            const SizedBox(height: 2),
            Text(label,
                style: TextStyle(
                    fontSize: 11,
                    color: on ? SLineColors.accentA : themeCtrl.muted)),
          ],
        ),
      ),
    );
  }
}


// ── Посты ────────────────────────────────────────────────────
class PostsPage extends StatefulWidget {
  final User user;
  final Profile? myProfile;
  const PostsPage({super.key, required this.user, this.myProfile});
  @override
  State<PostsPage> createState() => _PostsPageState();
}

class _PostsPageState extends State<PostsPage> {
  final List<Map<String, dynamic>> posts = [];
  StreamSubscription? sub;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    sub = FirebaseDatabase.instance
        .ref('tables/posts')
        .orderByChild('created_at')
        .limitToLast(50)
        .onValue
        .listen((ev) {
      final list = <Map<String, dynamic>>[];
      if (ev.snapshot.exists && ev.snapshot.value is Map) {
        final m = Map<String, dynamic>.from(ev.snapshot.value as Map);
        for (final e in m.entries) {
          if (e.value is Map) {
            final item = Map<String, dynamic>.from(e.value as Map);
            item['id'] = e.key;
            list.add(item);
          }
        }
        list.sort((a, b) {
          final aa = (a['created_at'] ?? '').toString();
          final bb = (b['created_at'] ?? '').toString();
          return bb.compareTo(aa);
        });
      }
      if (mounted) {
        setState(() {
          posts
            ..clear()
            ..addAll(list);
          loading = false;
        });
      }
    }, onError: (e) {
      if (mounted) {
        setState(() => loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(permissionHelp(e))));
      }
    });
  }

  @override
  void dispose() {
    sub?.cancel();
    super.dispose();
  }

  Future<void> _createPost() async {
    final textC = TextEditingController();
    String? imagePath;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Новый пост'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: textC,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText: 'Что нового?',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                if (imagePath != null)
                  Text('Фото выбрано',
                      style: TextStyle(color: themeCtrl.muted, fontSize: 12)),
                TextButton.icon(
                  onPressed: () async {
                    final x = await ImagePicker().pickImage(
                        source: ImageSource.gallery, imageQuality: 85);
                    if (x != null) setLocal(() => imagePath = x.path);
                  },
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Добавить фото'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Отмена')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Опубликовать')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final text = textC.text.trim();
    if (text.isEmpty && (imagePath == null || imagePath!.isEmpty)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Добавьте текст или фото')));
      }
      return;
    }
    try {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Публикация…')));
      }
      String? mediaUrl;
      if (imagePath != null && imagePath!.isNotEmpty) {
        mediaUrl = await B2Storage.uploadFile(
            File(imagePath!), 'posts', widget.user.uid);
      }
      final ref = FirebaseDatabase.instance.ref('tables/posts').push();
      final now = DateTime.now();
      await ref.set({
        'id': ref.key,
        'user_id': widget.user.uid,
        'author_name': widget.myProfile?.displayName ?? 'User',
        'author_avatar': widget.myProfile?.avatarUrl,
        'text': text,
        'media_url': mediaUrl,
        'created_at': now.toIso8601String(),
        'created_at_ms': now.millisecondsSinceEpoch,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Пост опубликован')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(permissionHelp(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: themeCtrl.bg,
      appBar: AppBar(
        title: const Text('Посты'),
        backgroundColor: themeCtrl.panel,
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: _createPost,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _createPost,
        backgroundColor: SLineColors.accentA,
        child: const Icon(Icons.edit, color: Colors.white),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : posts.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.dynamic_feed,
                          size: 48, color: themeCtrl.muted),
                      const SizedBox(height: 12),
                      Text('Пока нет постов',
                          style: TextStyle(color: themeCtrl.muted)),
                      const SizedBox(height: 12),
                      FilledButton(
                          onPressed: _createPost,
                          child: const Text('Создать пост')),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: posts.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final post = posts[i];
                    final name = (post['author_name'] ?? 'User').toString();
                    final text = (post['text'] ?? '').toString();
                    final media = (post['media_url'] ?? '').toString();
                    final av = post['author_avatar']?.toString();
                    final at = (post['created_at'] ?? '').toString();
                    final authorId = (post['author_id'] ?? post['user_id'] ?? '')
                        .toString();
                    final postId = (post['id'] ?? '').toString();
                    final likesMap = post['likes'] is Map
                        ? Map<String, dynamic>.from(post['likes'] as Map)
                        : <String, dynamic>{};
                    final likeCount = likesMap.length;
                    final liked = likesMap.containsKey(widget.user.uid);
                    final comments = post['comments'] is Map
                        ? Map<String, dynamic>.from(post['comments'] as Map)
                        : <String, dynamic>{};
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: themeCtrl.panel,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: themeCtrl.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            GestureDetector(
                              onTap: authorId.isEmpty
                                  ? null
                                  : () async {
                                      final p = await loadProfile(authorId);
                                      if (p != null && mounted) {
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => ProfilePage(
                                              user: widget.user,
                                              profile: p,
                                              isMe: authorId == widget.user.uid,
                                            ),
                                          ),
                                        );
                                      }
                                    },
                              child: _Avatar(
                                name: name,
                                color: SLineColors.accentA,
                                url: av,
                                size: 40,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(name,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: themeCtrl.text)),
                                  if (at.isNotEmpty)
                                    Text(
                                        at.length > 16
                                            ? at.substring(0, 16)
                                            : at,
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: themeCtrl.muted)),
                                ],
                              ),
                            ),
                          ]),
                          if (text.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(text,
                                style: TextStyle(
                                    fontSize: 15, color: themeCtrl.text)),
                          ],
                          if (media.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.network(
                                media,
                                width: double.infinity,
                                fit: BoxFit.cover,
                                headers: kMediaHeaders,
                                errorBuilder: (_, __, ___) => Container(
                                  height: 120,
                                  color: themeCtrl.input,
                                  alignment: Alignment.center,
                                  child: const Text('Фото недоступно'),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Row(children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: postId.isEmpty
                                  ? null
                                  : () async {
                                      final ref = FirebaseDatabase.instance
                                          .ref(
                                              'tables/posts/$postId/likes/${widget.user.uid}');
                                      if (liked) {
                                        await ref.remove();
                                      } else {
                                        await ref.set(true);
                                      }
                                    },
                              icon: Icon(
                                liked
                                    ? Icons.favorite
                                    : Icons.favorite_border,
                                color: liked
                                    ? SLineColors.danger
                                    : themeCtrl.muted,
                              ),
                            ),
                            Text('$likeCount',
                                style: TextStyle(color: themeCtrl.muted)),
                            const SizedBox(width: 12),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: postId.isEmpty
                                  ? null
                                  : () => _commentPost(postId, comments),
                              icon: Icon(Icons.chat_bubble_outline,
                                  color: themeCtrl.muted),
                            ),
                            Text('${comments.length}',
                                style: TextStyle(color: themeCtrl.muted)),
                          ]),
                          // Комментарии только по кнопке, не в ленте
                        ],
                      ),
                    );
                  },
                ),
    );
  }

  Future<void> _commentPost(
      String postId, Map<String, dynamic> existing) async {
    final ctrl = TextEditingController();
    final sorted = existing.entries.toList()
      ..sort((a, b) {
        final at = (a.value is Map
                ? (a.value as Map)['created_at']
                : 0) as int? ??
            0;
        final bt = (b.value is Map
                ? (b.value as Map)['created_at']
                : 0) as int? ??
            0;
        return at.compareTo(bt);
      });
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: themeCtrl.panel,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 12,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: themeCtrl.muted.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text('Комментарии (${existing.length})',
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: themeCtrl.text)),
              const SizedBox(height: 12),
              if (sorted.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text('Пока нет комментариев',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: themeCtrl.muted)),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(ctx).size.height * 0.4),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: sorted.length,
                    separatorBuilder: (_, __) => const Divider(height: 12),
                    itemBuilder: (_, i) {
                      final c = sorted[i].value is Map
                          ? Map<String, dynamic>.from(
                              sorted[i].value as Map)
                          : <String, dynamic>{};
                      final cText = (c['text'] ?? '').toString();
                      final cUid = (c['user_id'] ?? '').toString();
                      final isMeC = cUid == widget.user.uid;
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          radius: 16,
                          backgroundColor: SLineColors.accentA
                              .withValues(alpha: 0.2),
                          child: Text(
                            isMeC
                                ? 'Я'
                                : (cUid.isNotEmpty
                                    ? cUid[0].toUpperCase()
                                    : '?'),
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700),
                          ),
                        ),
                        title: Text(cText,
                            style: TextStyle(color: themeCtrl.text)),
                        subtitle: Text(
                          isMeC
                              ? 'Вы'
                              : (cUid.length > 8
                                  ? cUid.substring(0, 8)
                                  : cUid),
                          style: TextStyle(
                              fontSize: 11, color: themeCtrl.muted),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: ctrl,
                      maxLines: 2,
                      decoration: InputDecoration(
                        hintText: 'Написать комментарий…',
                        filled: true,
                        fillColor: themeCtrl.input,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: () async {
                      final t = ctrl.text.trim();
                      if (t.isEmpty) return;
                      try {
                        await FirebaseDatabase.instance
                            .ref('tables/posts/$postId/comments')
                            .push()
                            .set({
                          'user_id': widget.user.uid,
                          'text': t,
                          'created_at':
                              DateTime.now().millisecondsSinceEpoch,
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(permissionHelp(e))));
                        }
                      }
                    },
                    icon: const Icon(Icons.send_rounded),
                    style: IconButton.styleFrom(
                        backgroundColor: SLineColors.accentA),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
