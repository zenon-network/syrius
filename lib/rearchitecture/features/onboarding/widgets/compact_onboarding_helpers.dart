import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Breakpoint below which onboarding, lock, export, and mnemonic views switch
/// to phone-friendly compact spacing, vertical scrolling, and stacked controls.
const double kCompactOnboardingBreakpoint = 700;

/// Returns `true` when the current screen should render using the mobile /
/// compact responsive layout instead of the wide desktop layout.
bool isCompactOnboardingViewport(BuildContext context) {
  return MediaQuery.sizeOf(context).width < kCompactOnboardingBreakpoint ||
      platformCapabilities.isMobile;
}

/// Responsive segmented horizontal progress bar for compact viewports that
/// matches `ProgressBar`'s visual style without overflowing narrow widths.
class CompactStepProgressBar extends StatelessWidget {
  /// Creates a [CompactStepProgressBar].
  const CompactStepProgressBar({
    required this.currentLevel,
    this.numLevels = 5,
    super.key,
  });

  /// Number of completed segments to highlight.
  final int currentLevel;

  /// Total number of segments rendered.
  final int numLevels;

  @override
  Widget build(BuildContext context) {
    final List<Widget> children = <Widget>[];
    for (int i = 0; i < numLevels; i++) {
      if (i > 0) {
        children.add(const SizedBox(width: 8));
      }
      final bool isActive = currentLevel >= i + 1;
      children.add(
        Expanded(
          child: Container(
            height: 5,
            decoration: BoxDecoration(
              color: isActive
                  ? AppColors.znnColor
                  : AppColors.accessWalletContainersGray,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      );
    }
    return Row(children: children);
  }
}

/// Responsive 2-column numbered recovery phrase grid for phone viewports where
/// desktop's fixed-width `SeedGrid` would overflow horizontally.
class CompactSeedWordsGrid extends StatelessWidget {
  /// Creates a [CompactSeedWordsGrid].
  const CompactSeedWordsGrid({required this.seedWords, super.key});

  /// Ordered BIP-39 recovery words to display.
  final List<String> seedWords;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final int rowCount = (seedWords.length + 1) ~/ 2;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: List<Widget>.generate(rowCount, (int rowIndex) {
        final int leftIndex = rowIndex * 2;
        final int rightIndex = leftIndex + 1;
        return Padding(
          padding: EdgeInsets.only(bottom: rowIndex < rowCount - 1 ? 8 : 0),
          child: Row(
            children: <Widget>[
              Expanded(
                child: _buildWordCell(tokens, leftIndex, seedWords[leftIndex]),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: rightIndex < seedWords.length
                    ? _buildWordCell(tokens, rightIndex, seedWords[rightIndex])
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildWordCell(SyriusThemeTokens tokens, int index, String word) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tokens.znnGreen.withValues(alpha: 0.16),
              shape: BoxShape.circle,
              border: Border.all(color: tokens.znnGreen.withValues(alpha: 0.6)),
            ),
            child: Text(
              '${index + 1}',
              style: tokens.monoStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: tokens.znnGreen,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              word,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
