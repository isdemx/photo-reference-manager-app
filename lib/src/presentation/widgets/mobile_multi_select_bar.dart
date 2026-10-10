import 'package:flutter/material.dart';

/// The shared mobile action bar used whenever a masonry/gallery surface is in
/// multi-select mode. Keeping the shell here prevents each feature from
/// inventing a visually similar but behaviourally different popover.
class MobileMultiSelectBar extends StatelessWidget {
  const MobileMultiSelectBar({
    super.key,
    required this.actions,
  });

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          color: Colors.black54,
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: actions,
          ),
        ),
      );
}
