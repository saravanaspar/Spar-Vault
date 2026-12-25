import 'package:flutter/material.dart';

// Text colors keep at least 4.5:1 contrast on ink, panel and surface.
const ink = Color(0xFF0E1018);
const panel = Color(0xFF171A25);
const surface = Color(0xFF212535);
const borderSubtle = Color(0xFF2E3347);
const textColor = Color(0xFFF2F1ED);
const dimText = Color(0xFF9FA6C1);
const accent = Color(0xFFE0BB83);
const accentDim = Color(0xFF3A3431);
const noteColor = Color(0xFFA5B2FA);
const successColor = Color(0xFF4ADE9F);
const warningColor = Color(0xFFFBBF24);
const dangerColor = Color(0xFFFF8A8A);

/// Widths where the layout changes.
const railBreakpoint = 850.0, compactBreakpoint = 640.0;

/// Cards use 16, and everything nested inside them uses 12 or less.
const cardRadius = 16.0, controlRadius = 12.0;

const monoText = TextStyle(fontFamily: 'LocalMono');

ThemeData sparTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
      ).copyWith(
        primary: accent,
        onPrimary: const Color(0xFF2A1E08),
        secondaryContainer: accentDim,
        onSecondaryContainer: accent,
        surface: panel,
        onSurface: textColor,
        onSurfaceVariant: dimText,
        surfaceContainerLowest: ink,
        surfaceContainerLow: panel,
        surfaceContainer: panel,
        surfaceContainerHigh: surface,
        surfaceContainerHighest: surface,
        surfaceTint: Colors.transparent,
        outline: const Color(0xFF6B7391),
        outlineVariant: borderSubtle,
        error: dangerColor,
      );
  final control = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(controlRadius),
  );
  const label = TextStyle(
    fontFamily: 'LocalSans',
    fontSize: 14,
    fontWeight: FontWeight.w600,
  );
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        borderSide: BorderSide(color: color, width: width),
      );
  // Material's letter spacing is tuned for Roboto and looks loose in Inter.
  const tight = TextStyle(letterSpacing: 0);
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'LocalSans',
    textTheme: const TextTheme(
      titleMedium: tight,
      titleSmall: tight,
      bodyLarge: tight,
      bodyMedium: tight,
      bodySmall: tight,
      labelLarge: tight,
      labelMedium: tight,
      labelSmall: tight,
    ),
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: ink,
    // One comfortable size on every platform: 44 px targets, touch or mouse.
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: control,
        textStyle: label,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        foregroundColor: textColor,
        side: const BorderSide(color: Color(0xFF454C66)),
        shape: control,
        textStyle: label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 44),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: control,
        textStyle: label,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        foregroundColor: dimText,
        shape: control,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        minimumSize: const Size(64, 44),
        foregroundColor: dimText,
        side: const BorderSide(color: borderSubtle),
        shape: control,
        textStyle: label,
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: accent,
      foregroundColor: Color(0xFF2A1E08),
      extendedTextStyle: label,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: field(borderSubtle),
      enabledBorder: field(borderSubtle),
      focusedBorder: field(accent, 1.5),
      errorBorder: field(dangerColor),
      focusedErrorBorder: field(dangerColor, 1.5),
      labelStyle: const TextStyle(color: dimText),
      helperStyle: const TextStyle(color: dimText, fontSize: 12.5),
      errorStyle: const TextStyle(color: dangerColor, fontSize: 13),
      errorMaxLines: 3,
      helperMaxLines: 3,
    ),
    cardTheme: CardThemeData(
      color: panel,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: const BorderSide(color: borderSubtle),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: panel,
      insetPadding: const EdgeInsets.all(16),
      titleTextStyle: const TextStyle(
        fontFamily: 'LocalSans',
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: textColor,
      ),
      contentTextStyle: const TextStyle(
        fontFamily: 'LocalSans',
        fontSize: 14,
        height: 1.5,
        color: dimText,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: borderSubtle),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: panel,
      showDragHandle: true,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: ink,
      scrolledUnderElevation: 0,
      elevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: 'LocalSans',
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: textColor,
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: borderSubtle,
      space: 1,
      thickness: 1,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.transparent,
      selectedColor: accentDim,
      side: const BorderSide(color: borderSubtle),
      shape: control,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      labelStyle: const TextStyle(
        fontFamily: 'LocalSans',
        color: textColor,
        fontSize: 13,
      ),
    ),
    listTileTheme: const ListTileThemeData(
      titleTextStyle: TextStyle(
        fontFamily: 'LocalSans',
        color: textColor,
        fontSize: 15,
        height: 1.4,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: 'LocalSans',
        color: dimText,
        fontSize: 13,
        height: 1.4,
      ),
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: accent,
      unselectedLabelColor: dimText,
      indicatorColor: accent,
      dividerColor: borderSubtle,
      labelStyle: label,
      unselectedLabelStyle: TextStyle(fontFamily: 'LocalSans', fontSize: 14),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: ink,
      indicatorColor: accentDim,
      selectedIconTheme: IconThemeData(color: accent),
      unselectedIconTheme: IconThemeData(color: dimText),
      selectedLabelTextStyle: TextStyle(
        fontFamily: 'LocalSans',
        color: accent,
        fontWeight: FontWeight.w600,
        fontSize: 12,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontFamily: 'LocalSans',
        color: dimText,
        fontSize: 12,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: panel,
      indicatorColor: accentDim,
      height: 72,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? accent : dimText,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: 'LocalSans',
          fontSize: 12,
          color: states.contains(WidgetState.selected) ? accent : dimText,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w400,
        ),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderSubtle),
      ),
      textStyle: const TextStyle(
        fontFamily: 'LocalSans',
        color: textColor,
        fontSize: 12,
      ),
    ),
  );
}
