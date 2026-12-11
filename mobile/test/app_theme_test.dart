import 'package:agrocrew/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('light theme provides consistent app bars and accessible controls', () {
    final theme = AppTheme.light;

    expect(theme.useMaterial3, isTrue);
    expect(theme.appBarTheme.centerTitle, isFalse);
    expect(theme.appBarTheme.elevation, 0);
    expect(theme.appBarTheme.titleTextStyle?.fontWeight, FontWeight.w700);
    expect(
      theme.filledButtonTheme.style?.minimumSize?.resolve({}),
      const Size(64, 52),
    );
    expect(
      theme.outlinedButtonTheme.style?.minimumSize?.resolve({}),
      const Size(64, 52),
    );
    expect(
      theme.textButtonTheme.style?.minimumSize?.resolve({}),
      const Size(48, 48),
    );
  });
}
