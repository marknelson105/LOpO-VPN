import 'package:flutter/widgets.dart';

import 'simple_home_page.dart';

/// Entry shell used by `_Root` in `lib/main.dart`.
/// Renders [SimpleHomePage] in Persian RTL by default while allowing users to
/// open the original advanced `HomePage` in LTR when needed.
class CustomEntryShell extends StatelessWidget {
  const CustomEntryShell({super.key});

  @override
  Widget build(BuildContext context) {
    return const Directionality(
      textDirection: TextDirection.rtl,
      child: SimpleHomePage(),
    );
  }
}
