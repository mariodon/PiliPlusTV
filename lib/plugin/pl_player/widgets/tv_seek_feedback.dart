import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:material_ui/material_ui.dart';

class TvSeekFeedback extends StatelessWidget {
  const TvSeekFeedback({
    super.key,
    required this.target,
    required this.total,
  });

  final Duration target;
  final Duration total;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, constraints) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          '${DurationUtils.formatDuration(target.inSeconds)} / '
          '${DurationUtils.formatDuration(total.inSeconds)}',
          style: TextStyle(
            color: Colors.white,
            fontSize: constraints.maxWidth >= 1400 ? 40 : 30,
            fontWeight: FontWeight.w600,
            height: 1.2,
            shadows: const [
              Shadow(color: Colors.black, blurRadius: 4, offset: Offset(0, 1)),
            ],
          ),
        ),
      ),
    ),
  );
}
