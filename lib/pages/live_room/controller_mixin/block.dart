part of 'package:PiliPlus/pages/live_room/controller.dart';

mixin _LiveBlockMixin on _LiveMedalMixin {
  final _blockRules = LiveDanmakuBlockRules();

  Future<void> _fetchBlockRules() async {
    medalController = Get.putOrFind(FansMedalController.new);

    final res = await LiveHttp.getLiveInfoByUser(roomId);
    if (res case Success(:final response)) {
      final medal = response.medal;
      if (medal != null) {
        _handleMedalInfo(medal, isInit: true);
      }

      final shieldInfo = response.shieldInfo;
      if (shieldInfo == null) return;
      if (shieldInfo.keywordList case final keywordList?) {
        _blockRules.keywords
          ..clear()
          ..addAll(keywordList);
      }
      if (shieldInfo.shieldUserList case final shieldUserList?) {
        _blockRules.uids
          ..clear()
          ..addAll(shieldUserList.map((e) => e.uid));
      }
    }
  }

  void updateBlockRules(List<String> keywords, Iterable<int> uids) {
    _blockRules.update(keywords, uids);
  }

  bool isBlocked(String text, Object uid) {
    return _blockRules.isBlocked(text, uid);
  }
}
