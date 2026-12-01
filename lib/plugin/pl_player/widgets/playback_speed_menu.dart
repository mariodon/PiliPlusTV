import 'package:PiliPlus/plugin/pl_player/widgets/player_popup_menu_item.dart';
import 'package:material_ui/material_ui.dart';

class PlaybackSpeedMenu extends StatelessWidget {
  const PlaybackSpeedMenu({
    super.key,
    required this.isTv,
    required this.speed,
    required this.speeds,
    required this.onSelected,
  });

  final bool isTv;
  final double speed;
  final List<double> speeds;
  final ValueChanged<double> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<double>(
    tooltip: '倍速',
    requestFocus: isTv,
    initialValue: speed,
    color: Colors.black.withValues(alpha: isTv ? 0.95 : 0.8),
    onSelected: onSelected,
    itemBuilder: (_) => [
      for (final value in speeds)
        if (isTv)
          PlayerPopupMenuItem<double>(
            isTv: true,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            value: value,
            child: Semantics(
              selected: value == speed,
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: value == speed
                        ? const Icon(Icons.check, color: Colors.white, size: 20)
                        : null,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${value}X',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                    semanticsLabel: '$value倍速',
                  ),
                ],
              ),
            ),
          )
        else
          PopupMenuItem<double>(
            height: 35,
            padding: const EdgeInsets.only(left: 30),
            value: value,
            child: Text(
              '${value}X',
              style: const TextStyle(color: Colors.white, fontSize: 13),
              semanticsLabel: '$value倍速',
            ),
          ),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        '${speed}X',
        style: const TextStyle(color: Colors.white, fontSize: 13),
        semanticsLabel: '$speed倍速',
      ),
    ),
  );
}
