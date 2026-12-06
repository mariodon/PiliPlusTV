import 'dart:convert';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:material_ui/material_ui.dart' show Colors;

/// Shared video rendering, including the normal player's malformed-special guard.
void addVideoDanmaku(
  DanmakuController<DanmakuExtra> controller,
  DanmakuElem element, {
  required int weight,
  required bool blockColorful,
  required bool showVipDanmaku,
}) {
  if (element.weight < weight) return;
  if (element.mode == 7) {
    try {
      controller.addDanmaku(
        SpecialDanmakuContentItem<DanmakuExtra>.fromList(
          DmUtils.decimalToColor(element.color),
          element.fontsize.toDouble(),
          jsonDecode(element.content.replaceAll('\n', '\\n')),
          extra: VideoDanmaku(
            id: element.id.toInt(),
            mid: element.midHash,
            like: element.likeCount.toInt(),
          ),
        ),
      );
    } catch (_) {}
  } else {
    controller.addDanmaku(
      DanmakuContentItem<DanmakuExtra>(
        element.content,
        color: blockColorful
            ? Colors.white
            : DmUtils.decimalToColor(element.color),
        type: DmUtils.getPosition(element.mode),
        isColorful:
            showVipDanmaku &&
            element.colorful == DmColorfulType.VipGradualColor,
        count: element.count > 1 ? element.count : null,
        selfSend: element.isSelf,
        extra: VideoDanmaku(
          id: element.id.toInt(),
          mid: element.midHash,
          like: element.likeCount.toInt(),
        ),
      ),
    );
  }
}

sealed class DanmakuExtra {
  Object get mid;
  Object get id;

  const DanmakuExtra();
}

class VideoDanmaku extends DanmakuExtra {
  @override
  final int id;
  @override
  final String mid;

  int like;

  bool isLike;

  VideoDanmaku({
    required this.id,
    required this.mid,
    this.like = 0,
    this.isLike = false,
  });
}

class LiveDanmaku extends DanmakuExtra {
  @override
  final Object id;
  @override
  final int mid;

  final int dmType;

  final Object ts;
  final Object ct;

  const LiveDanmaku({
    required this.id,
    required this.mid,
    required this.dmType,
    required this.ts,
    required this.ct,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'mid': mid,
    'dm_type': dmType,
    'ts': ts,
    'ct': ct,
  };
}
