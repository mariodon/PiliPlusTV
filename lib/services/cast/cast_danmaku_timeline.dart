import 'dart:collection';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart'
    show DanmakuElem, DmSegMobileReply;
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:dio/dio.dart';
import 'package:protobuf/protobuf.dart' show InvalidProtocolBufferException;

abstract interface class CastDanmakuSource {
  /// [segmentIndex] is one-based; element progress is absolute milliseconds.
  Future<List<DanmakuElem>> load(int cid, int segmentIndex);

  void dispose();
}

class CastDanmakuFailure implements Exception {
  const CastDanmakuFailure({this.statusCode, this.reason});

  final int? statusCode;
  final String? reason;

  @override
  String toString() {
    if (statusCode != null) {
      return 'Cast danmaku request failed (HTTP $statusCode)';
    }
    if (reason != null) {
      return 'Cast danmaku request failed ($reason)';
    }
    return 'Cast danmaku request failed';
  }
}

/// Uses an isolated Dio client without Request/GrpcReq cookies or account state.
class AppCastDanmakuSource implements CastDanmakuSource {
  AppCastDanmakuSource({Dio? client})
    : _client =
          client ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
            ),
          );

  final Dio _client;
  final CancelToken _cancel = CancelToken();
  bool _disposed = false;

  @override
  Future<List<DanmakuElem>> load(int cid, int segmentIndex) async {
    if (_disposed) throw StateError('Cast danmaku source disposed');
    late Response<List<int>> response;
    try {
      response = await _client.get<List<int>>(
        'https://api.bilibili.com/x/v2/dm/web/seg.so',
        queryParameters: {
          'type': 1,
          'oid': cid,
          'segment_index': segmentIndex,
        },
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: false,
          headers: {
            'user-agent': BrowserUa.pc,
            'referer': 'https://www.bilibili.com/',
          },
        ),
        cancelToken: _cancel,
      );
    } on DioException catch (error) {
      if (_disposed) throw StateError('Cast danmaku source disposed');
      throw CastDanmakuFailure(
        statusCode: error.response?.statusCode,
        reason: error.type.name,
      );
    }
    if (_disposed) throw StateError('Cast danmaku source disposed');
    if (response.statusCode != 200 || response.data == null) {
      throw CastDanmakuFailure(statusCode: response.statusCode);
    }
    try {
      final reply = DmSegMobileReply.fromBuffer(response.data!);
      return reply.state == 1 ? <DanmakuElem>[] : reply.elems;
    } on InvalidProtocolBufferException {
      throw const CastDanmakuFailure(reason: 'invalid protobuf');
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancel.cancel();
    _client.close(force: true);
  }
}

class CastDanmakuTimeline {
  CastDanmakuTimeline({
    required this.cid,
    CastDanmakuSource? source,
    this.filters,
    this.mergeDanmaku = false,
  }) : _source = source ?? AppCastDanmakuSource();

  final int cid;
  final CastDanmakuSource _source;
  final RuleFilter? filters;
  final bool mergeDanmaku;
  final _segments = SplayTreeMap<int, List<DanmakuElem>>();
  final _pending = <int, Future<void>>{};
  bool _disposed = false;

  bool containsPosition(int milliseconds) =>
      !_disposed &&
      milliseconds >= 0 &&
      _segments.containsKey(milliseconds ~/ DmUtils.segLength);

  Future<void> prepare(int milliseconds) async {
    if (_disposed) throw StateError('Cast danmaku timeline disposed');
    final segment = milliseconds <= 0 ? 0 : milliseconds ~/ DmUtils.segLength;
    if (_segments.containsKey(segment)) return;
    return _pending.putIfAbsent(segment, () => _loadSegment(segment));
  }

  Future<void> _loadSegment(int segment) async {
    try {
      final elems = await _source.load(cid, segment + 1);
      if (_disposed) return;
      _filterAndSort(elems);
      _segments[segment] = elems;
    } finally {
      _pending.remove(segment);
    }
  }

  void _filterAndSort(List<DanmakuElem> elems) {
    if (elems.isEmpty) return;
    final uniques = mergeDanmaku ? <String, DanmakuElem>{} : null;
    final ruleFilter = filters;
    final shouldFilter = ruleFilter != null && ruleFilter.count != 0;
    var retained = 0;
    for (final elem in elems) {
      if (uniques != null) {
        final existing = uniques[elem.content];
        if (existing != null) {
          existing.count++;
          continue;
        }
        uniques[elem.content] = elem..count = 1;
      }
      if (shouldFilter && ruleFilter.remove(elem)) continue;
      elems[retained++] = elem;
    }
    elems
      ..removeRange(retained, elems.length)
      ..sort((a, b) => a.progress.compareTo(b.progress));
  }

  /// Returns cached elements in (fromExclusiveMs, toInclusiveMs].
  Iterable<DanmakuElem> between(
    int fromExclusiveMs,
    int toInclusiveMs,
  ) sync* {
    if (_disposed || toInclusiveMs <= fromExclusiveMs) return;
    for (final elems in _segments.values) {
      final end = _upperBound(elems, toInclusiveMs);
      for (
        var index = _upperBound(elems, fromExclusiveMs);
        index < end;
        index++
      ) {
        yield elems[index];
      }
    }
  }

  static int _upperBound(List<DanmakuElem> elems, int progress) {
    var low = 0;
    var high = elems.length;
    while (low < high) {
      final middle = low + ((high - low) >> 1);
      if (elems[middle].progress <= progress) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _segments.clear();
    _pending.clear();
    _source.dispose();
  }
}
