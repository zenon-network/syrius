import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

void main() {
  group('AppTheme and newLightTheme/newDarkTheme', () {
    final List<({String name, ThemeData theme, SyriusThemeTokens tokens})>
    appThemes = <({String name, ThemeData theme, SyriusThemeTokens tokens})>[
      (
        name: 'AppTheme.lightTheme',
        theme: AppTheme.lightTheme,
        tokens: SyriusThemeTokens.light,
      ),
      (
        name: 'AppTheme.darkTheme',
        theme: AppTheme.darkTheme,
        tokens: SyriusThemeTokens.dark,
      ),
    ];

    final List<({String name, ThemeData theme, SyriusThemeTokens tokens})>
    newThemes = <({String name, ThemeData theme, SyriusThemeTokens tokens})>[
      (
        name: 'newLightTheme',
        theme: newLightTheme,
        tokens: SyriusThemeTokens.light,
      ),
      (
        name: 'newDarkTheme',
        theme: newDarkTheme,
        tokens: SyriusThemeTokens.dark,
      ),
    ];

    for (final (:String name, :ThemeData theme, :SyriusThemeTokens tokens)
        in appThemes) {
      test('$name merges Material 3 Typography defaults into textTheme', () {
        final TextTheme textTheme = theme.textTheme;

        // Unspecified M3 text slots must remain populated from Typography.
        expect(textTheme.displayLarge, isNotNull);
        expect(textTheme.displayMedium, isNotNull);
        expect(textTheme.displaySmall, isNotNull);
        expect(textTheme.titleLarge, isNotNull);
        expect(textTheme.labelLarge, isNotNull);
        expect(textTheme.labelMedium, isNotNull);
        expect(textTheme.labelSmall, isNotNull);

        // Customized slots must inherit default decoration & fontFamily while
        // preserving Syrius sizes, weights, colors, and fallbacks.
        final List<TextStyle?> customizedStyles = <TextStyle?>[
          textTheme.bodyLarge,
          textTheme.bodyMedium,
          textTheme.bodySmall,
          textTheme.titleMedium,
          textTheme.titleSmall,
          textTheme.headlineLarge,
          textTheme.headlineMedium,
          textTheme.headlineSmall,
        ];
        for (final TextStyle? style in customizedStyles) {
          expect(style, isNotNull);
          expect(style!.decoration, TextDecoration.none);
          expect(style.fontFamily, isNotNull);
          expect(style.fontFamilyFallback, SyriusThemeTokens.sansFontFallback);
        }

        expect(textTheme.bodyLarge?.fontSize, 14);
        expect(textTheme.bodyLarge?.color, tokens.textPrimary);
        expect(textTheme.bodyMedium?.fontSize, 13);
        expect(textTheme.bodyMedium?.color, tokens.textPrimary);
        expect(textTheme.bodySmall?.fontSize, 11);
        expect(textTheme.bodySmall?.color, tokens.textSecondary);
        expect(textTheme.titleMedium?.fontSize, 13);
        expect(textTheme.titleMedium?.color, tokens.textSecondary);
        expect(textTheme.titleSmall?.fontSize, 11);
        expect(textTheme.titleSmall?.color, tokens.textMuted);
        expect(textTheme.headlineLarge?.fontSize, 26);
        expect(textTheme.headlineMedium?.fontSize, 22);
        expect(textTheme.headlineSmall?.fontSize, 16);
      });

      testWidgets('$name resolves merged textTheme inside MaterialApp', (
        WidgetTester tester,
      ) async {
        late ThemeData resolved;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Builder(
              builder: (BuildContext context) {
                resolved = Theme.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );

        expect(resolved.textTheme.displayLarge, isNotNull);
        expect(resolved.textTheme.titleLarge, isNotNull);
        expect(resolved.textTheme.labelLarge, isNotNull);
        expect(resolved.textTheme.bodyMedium?.decoration, TextDecoration.none);
        expect(resolved.textTheme.bodyMedium?.fontFamily, isNotNull);
        expect(resolved.extension<SyriusThemeTokens>(), same(tokens));
      });

      test('$name preserves checkboxTheme disabled null fill parity', () {
        final WidgetStateProperty<Color?>? fillColor =
            theme.checkboxTheme.fillColor;
        expect(fillColor, isNotNull);

        expect(fillColor!.resolve(<WidgetState>{}), Colors.transparent);
        expect(
          fillColor.resolve(<WidgetState>{WidgetState.selected}),
          tokens.znnBrand,
        );
        expect(fillColor.resolve(<WidgetState>{WidgetState.disabled}), isNull);
        expect(
          fillColor.resolve(<WidgetState>{
            WidgetState.disabled,
            WidgetState.selected,
          }),
          isNull,
        );
      });

      test('$name preserves AppTheme-specific configuration', () {
        expect(theme.extension<SyriusThemeTokens>(), same(tokens));
        expect(theme.tooltipTheme.decoration, isA<BoxDecoration>());
        expect(theme.inputDecorationTheme.filled, isFalse);
        expect(theme.inputDecorationTheme.iconColor, isNull);
        expect(theme.unselectedWidgetColor, tokens.textMuted);

        final WidgetStateProperty<Color?>? outlinedFg =
            theme.outlinedButtonTheme.style?.foregroundColor;
        expect(outlinedFg?.resolve(<WidgetState>{}), tokens.textPrimary);
        expect(
          outlinedFg?.resolve(<WidgetState>{WidgetState.disabled}),
          tokens.textMuted,
        );
      });
    }

    for (final (:String name, :ThemeData theme, :SyriusThemeTokens tokens)
        in newThemes) {
      test('$name preserves checkboxTheme fill parity across states', () {
        final WidgetStateProperty<Color?>? fillColor =
            theme.checkboxTheme.fillColor;
        expect(fillColor, isNotNull);

        expect(fillColor!.resolve(<WidgetState>{}), Colors.transparent);
        expect(
          fillColor.resolve(<WidgetState>{WidgetState.selected}),
          tokens.znnBrand,
        );
        expect(
          fillColor.resolve(<WidgetState>{WidgetState.disabled}),
          Colors.transparent,
        );
        expect(
          fillColor.resolve(<WidgetState>{
            WidgetState.disabled,
            WidgetState.selected,
          }),
          tokens.znnBrand,
        );
      });

      test('$name preserves redesign-specific configuration', () {
        expect(theme.extension<SyriusThemeTokens>(), same(tokens));
        expect(theme.tooltipTheme.decoration, isNull);
        expect(theme.inputDecorationTheme.filled, isTrue);
        expect(
          theme.inputDecorationTheme.floatingLabelBehavior,
          FloatingLabelBehavior.always,
        );
        expect(theme.inputDecorationTheme.iconColor, tokens.znnInk);
        expect(theme.inputDecorationTheme.prefixIconColor, tokens.textMuted);
        expect(
          theme.inputDecorationTheme.suffixIconColor,
          tokens.textSecondary,
        );
        expect(theme.filledButtonTheme.style, isNotNull);
        expect(theme.iconButtonTheme.style, isNotNull);
      });
    }
  });
}
