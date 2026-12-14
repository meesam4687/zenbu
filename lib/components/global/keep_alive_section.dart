import 'package:material_ui/material_ui.dart';

class KeepAliveSection extends StatefulWidget {
  const KeepAliveSection({super.key, required this.child});

  final Widget child;

  @override
  State<KeepAliveSection> createState() => _KeepAliveSectionState();
}

class _KeepAliveSectionState extends State<KeepAliveSection>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return RepaintBoundary(child: widget.child);
  }
}
