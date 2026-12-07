import 'dart:convert';

import 'package:PiliPlus/models/model_owner.dart';
import 'package:PiliPlus/models_new/live/live_danmaku/danmaku_msg.dart';
import 'package:PiliPlus/models_new/live/live_danmaku/live_emote.dart';
import 'package:PiliPlus/models_new/live/live_medal_wall/uinfo_medal.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:material_ui/material_ui.dart' show Colors;

class LiveDanmakuBlockRules {
  final List<String> keywords = [];
  final Set<int> uids = {};

  void update(Iterable<String> keywords, Iterable<int> uids) {
    this.keywords
      ..clear()
      ..addAll(keywords);
    this.uids
      ..clear()
      ..addAll(uids);
  }

  bool isBlocked(String text, Object uid) =>
      keywords.any(text.contains) || uids.contains(uid);
}

/// The floating item is shared; chat-only emotes/medals are decoded on demand.
class ParsedLiveDanmaku {
  final DanmakuContentItem<DanmakuExtra> item;
  final List<dynamic> _info;
  final Map<String, dynamic> _extra;

  const ParsedLiveDanmaku._(this.item, this._info, this._extra);

  DanmakuMsg toChatMessage({required bool showMedal}) {
    final first = _info[0];
    final user = first[15]['user'];
    final replyMid = _extra['reply_mid'];
    return DanmakuMsg(
      name: user['base']['name'],
      text: _info[1],
      emots: (_extra['emots'] as Map<String, dynamic>?)?.map(
        (key, value) => MapEntry(key, BaseEmote.fromJson(value)),
      ),
      uemote: first[13] is Map<String, dynamic>
          ? BaseEmote.fromJson(first[13])
          : null,
      extra: item.extra as LiveDanmaku,
      reply: replyMid != null && replyMid != 0
          ? Owner(mid: replyMid, name: _extra['reply_uname'])
          : null,
      medalInfo: showMedal ? UinfoMedal.lightMedal(user['medal']) : null,
    );
  }
}

/// Invalid individual messages never poison the remainder of a live packet.
ParsedLiveDanmaku? parseLiveDanmaku(
  dynamic object, {
  LiveDanmakuBlockRules? rules,
  required bool blockColorful,
  required int? selfUid,
}) {
  try {
    final command = object['cmd'];
    if (command is! String ||
        (command != 'DANMU_MSG' && !command.startsWith('DANMU_MSG:'))) {
      return null;
    }
    final info = object['info'] as List<dynamic>;
    final content = info[0][15];
    final uid = content['user']['uid'] as int;
    final text = info[1] as String;
    if (rules?.isBlocked(text, uid) ?? false) return null;
    final extra = jsonDecode(content['extra']) as Map<String, dynamic>;
    final checkInfo = info[9];
    final liveExtra = LiveDanmaku(
      id: extra['id_str'],
      mid: uid,
      dmType: extra['dm_type'],
      ts: checkInfo['ts'],
      ct: checkInfo['ct'],
    );
    return ParsedLiveDanmaku._(
      DanmakuContentItem<DanmakuExtra>(
        text,
        color: blockColorful
            ? Colors.white
            : DmUtils.decimalToColor(extra['color']),
        type: DmUtils.getPosition(extra['mode']),
        selfSend: uid == selfUid,
        extra: liveExtra,
      ),
      info,
      extra,
    );
  } catch (_) {
    return null;
  }
}
