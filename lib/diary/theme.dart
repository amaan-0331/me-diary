import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// The diary's own look: a warm, dark page, amber for what you can do,
/// Literata for your words and Inter for everything else. Quiet on purpose:
/// this is somewhere to write.
abstract final class Tone {
  static const page = Color(0xFF121319);
  static const card = Color(0xFF1C1E27);
  static const raised = Color(0xFF252833);
  static const bar = Color(0xFF16171E);
  static const edge = Color(0xFF2E3140);
  static const rule = Color(0xFF252833);
  static const handle = Color(0xFF3A3D4C);
  static const text = Color(0xFFEEEAE3);
  static const soft = Color(0xFFD6D3CC);
  static const sub = Color(0xFFA3A3AF);
  static const faint = Color(0xFF868794);
  static const dim = Color(0xFF5E6070);
  static const amber = Color(0xFFF0B46A);
  static const onAmber = Color(0xFF1A1208);
  static const amberWash = Color(0xFF2A2419);
  static const warm = Color(0xFF221E1A);
  static const warmEdge = Color(0xFF3A3127);
}

/// Soft shadows for the few things that float. Drawn as blurred box shadows
/// rather than Material elevation: elevation shadows are made for opaque,
/// light surfaces and turn into a hard dark rim on this page.
abstract final class Lift {
  /// The write button.
  static const button = [BoxShadow(color: Color(0x73000000), blurRadius: 24, offset: Offset(0, 8))];

  /// Cards over the lines, like the memory caption.
  static const card = [BoxShadow(color: Color(0x73000000), blurRadius: 30, offset: Offset(0, 10))];

  /// The top edge of a sheet over the live preview.
  static const sheet = [BoxShadow(color: Color(0x59000000), blurRadius: 24, offset: Offset(0, -6))];
}

abstract final class Txt {
  /// Literata: what you wrote, and the big headings.
  static TextStyle serif(double size, {Color color = Tone.text, double height = 1.5, FontWeight weight = FontWeight.w400, FontStyle? style}) =>
      TextStyle(fontFamily: 'Literata', fontSize: size, height: height, color: color, fontWeight: weight, fontStyle: style);

  /// Inter: everything else.
  static TextStyle sans(double size, {Color color = Tone.text, FontWeight weight = FontWeight.w400, double? height, double? spacing}) =>
      TextStyle(fontFamily: 'Inter', fontSize: size, color: color, fontWeight: weight, height: height, letterSpacing: spacing);

  /// Small capitals over a section: "THIS WEEK", "ON THIS DAY · 2025".
  static TextStyle caps({Color color = Tone.sub, double size = 12.5}) =>
      sans(size, color: color, weight: FontWeight.w600, spacing: size * .08);
}

ThemeData diaryTheme() {
  const scheme = ColorScheme.dark(
    primary: Tone.amber,
    onPrimary: Tone.onAmber,
    secondary: Tone.amber,
    onSecondary: Tone.onAmber,
    surface: Tone.card,
    onSurface: Tone.text,
    onSurfaceVariant: Tone.sub,
    outline: Tone.edge,
    outlineVariant: Tone.rule,
    error: Color(0xFFF2766B),
    surfaceContainerLowest: Tone.page,
    surfaceContainerLow: Tone.bar,
    surfaceContainer: Tone.card,
    surfaceContainerHigh: Tone.card,
    surfaceContainerHighest: Tone.raised,
    surfaceTint: Colors.transparent,
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, fontFamily: 'Inter');
  return base.copyWith(
    scaffoldBackgroundColor: Tone.page,
    canvasColor: Tone.page,
    textTheme: base.textTheme.apply(bodyColor: Tone.text, displayColor: Tone.text, fontFamily: 'Inter'),
    dividerTheme: const DividerThemeData(color: Tone.rule, thickness: 1, space: 1),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: Tone.amber,
      selectionColor: Color(0x55F0B46A),
      selectionHandleColor: Tone.amber,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Tone.card,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: Color(0xB808090C),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      showDragHandle: false,
      // The dimmed page behind already sets a sheet apart; no shadow.
      elevation: 0,
      modalElevation: 0,
      shadowColor: Colors.transparent,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Tone.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      titleTextStyle: Txt.serif(22),
      contentTextStyle: Txt.sans(15, color: Tone.sub, height: 1.5),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Tone.raised,
      contentTextStyle: Txt.sans(14),
      actionTextColor: Tone.amber,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Tone.raised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      textStyle: Txt.sans(15),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: Tone.amber, textStyle: Txt.sans(15, weight: FontWeight.w600)),
    ),
    inputDecorationTheme: const InputDecorationTheme(border: InputBorder.none, hintStyle: TextStyle(color: Tone.faint)),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Tone.amber),
    splashFactory: InkSparkle.splashFactory,
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {for (final p in TargetPlatform.values) p: const _DiaryTransitions()},
    ),
  );
}

final _theme = diaryTheme();

/// Wraps a diary page: its theme and light status-bar icons, over a plain
/// page.
class DiaryPage extends StatelessWidget {
  const DiaryPage({super.key, required this.child, this.over = false});

  final Widget child;

  /// See-through, over the valley.
  final bool over;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: over ? Colors.transparent : Tone.page,
        child: Theme(
          data: _theme,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light.copyWith(
              systemNavigationBarColor: over ? Colors.transparent : Tone.bar,
              statusBarColor: Colors.transparent,
            ),
            child: DefaultTextStyle(style: Txt.sans(15), child: child),
          ),
        ),
      );
}

/// A diary page as a route.
/// With [over], what's behind stays in view: the page draws its own ground.
Route<T> diaryRoute<T>(WidgetBuilder builder, {String? name, bool sheet = false, bool over = false}) => PageRouteBuilder<T>(
      settings: RouteSettings(name: name),
      opaque: !over,
      transitionDuration: Duration(milliseconds: sheet ? 380 : 320),
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (context, _, _) => DiaryPage(over: over, child: Builder(builder: builder)),
      transitionsBuilder: (context, animation, secondary, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween(begin: Offset(0, sheet ? .08 : .03), end: Offset.zero).animate(curved),
            child: child,
          ),
        );
      },
    );

class _DiaryTransitions extends PageTransitionsBuilder {
  const _DiaryTransitions();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic), child: child);
}
