import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/redesign.dart';

Widget _wrapApp(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? AppTheme.darkTheme,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

void main() {
  for (final bool compact in <bool>[true, false]) {
    testWidgets('SyriusSegmentedControl (compact: $compact) fits the selected '
        'pill inside the track from the first frame', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          SyriusSegmentedControl<int>(
            compact: compact,
            selected: 2,
            onChanged: (_) {},
            options: const <SyriusSegmentOption<int>>[
              SyriusSegmentOption<int>(value: 1, label: '1 min'),
              SyriusSegmentOption<int>(value: 2, label: '2 min'),
            ],
          ),
        ),
      );
      final Finder control = find.byType(SyriusSegmentedControl<int>);
      final Size sizeBeforeThumb = tester.getSize(control);
      expect(find.byType(AnimatedPositioned), findsNothing);

      await tester.pump();

      final Finder thumb = find.byType(AnimatedPositioned);
      expect(thumb, findsOneWidget);
      // The control must not resize when the sliding pill takes over.
      expect(tester.getSize(control), sizeBeforeThumb);

      final Rect track = tester.getRect(
        find.ancestor(of: thumb, matching: find.byType(Stack)).first,
      );
      final Rect pill = tester.getRect(
        find.descendant(of: thumb, matching: find.byType(DecoratedBox)),
      );
      expect(pill.top, greaterThanOrEqualTo(track.top));
      expect(pill.bottom, lessThanOrEqualTo(track.bottom));
      expect(pill.height, track.height);
    });
  }

  testWidgets('SyriusHeroBanner light field fills the banner to its corners', (
    WidgetTester tester,
  ) async {
    const Key boundaryKey = Key('hero_boundary');
    const double width = 360;
    const double height = 260;
    await tester.pumpWidget(
      _wrapApp(
        const RepaintBoundary(
          key: boundaryKey,
          child: SizedBox(
            width: width,
            height: height,
            child: SyriusHeroBanner(
              borderRadius: 0,
              padding: EdgeInsets.zero,
              animate: false,
              child: SizedBox.expand(),
            ),
          ),
        ),
        theme: AppTheme.lightTheme,
      ),
    );

    final RenderRepaintBoundary boundary = tester
        .renderObject<RenderRepaintBoundary>(find.byKey(boundaryKey));
    late final ByteData pixels;
    await tester.runAsync(() async {
      final ui.Image image = await boundary.toImage();
      pixels = (await image.toByteData())!;
      image.dispose();
    });
    int channelDifference(Offset a, Offset b) {
      int largest = 0;
      for (int channel = 0; channel < 3; channel++) {
        int valueAt(Offset p) => pixels.getUint8(
          (p.dy.toInt() * width.toInt() + p.dx.toInt()) * 4 + channel,
        );
        final int difference = (valueAt(a) - valueAt(b)).abs();
        if (difference > largest) {
          largest = difference;
        }
      }
      return largest;
    }

    // A gap along an edge shows as a jump between neighbouring pixels.
    for (double x = 1; x < width; x += 1) {
      for (double y = 1; y < 12; y += 1) {
        for (final double row in <double>[y, height - 1 - y]) {
          expect(
            channelDifference(Offset(x, row), Offset(x, row - 1)),
            lessThan(4),
            reason: 'Visible edge at ($x, $row)',
          );
        }
      }
    }
  });
}
