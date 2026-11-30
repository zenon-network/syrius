import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Screen asking the user to confirm three seed words (Screen 45 `#seed-quiz`).
///
/// Each position validates immediately on click or drag-and-drop: a correct
/// choice fills green, while a wrong choice shakes 4px twice over 220ms.
///
/// When `onVerified` is provided (for example, in the guided deferred mobile
/// backup flow), the 4-step onboarding stepper is omitted and confirming after
/// all words verify invokes `onVerified` at most once. When `onBack` is
/// provided, tapping Back invokes it instead of popping the route.
class NewWalletConfirmSeedScreen extends StatelessWidget {
  /// Creates a [NewWalletConfirmSeedScreen].
  const NewWalletConfirmSeedScreen(
    this._seedWords, {
    this._randomIndexes,
    this._onVerified,
    this._onBack,
    super.key,
  });

  final List<String> _seedWords;
  final List<int>? _randomIndexes;
  final VoidCallback? _onVerified;
  final VoidCallback? _onBack;

  @override
  Widget build(BuildContext context) {
    return _View(
      seedWords: _seedWords,
      randomIndexes: _randomIndexes,
      onVerified: _onVerified,
      onBack: _onBack,
    );
  }
}

class _View extends StatefulWidget {
  const _View({
    required this._seedWords,
    this._randomIndexes,
    this._onVerified,
    this._onBack,
  });

  final List<String> _seedWords;
  final List<int>? _randomIndexes;
  final VoidCallback? _onVerified;
  final VoidCallback? _onBack;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> with TickerProviderStateMixin {
  final List<int> _randomIndexes = <int>[];
  final Set<int> _verifiedIndexes = <int>{};
  final Map<int, List<String>> _choicesByIndex = <int, List<String>>{};
  final Map<int, AnimationController> _shakeControllers =
      <int, AnimationController>{};
  final Map<int, String?> _wrongSelectionByIndex = <int, String?>{};
  bool _verifiedCallbackDispatched = false;

  @override
  void initState() {
    super.initState();
    _initRandomIndexes();
    _buildChoices();
    for (final int idx in _randomIndexes) {
      _shakeControllers[idx] = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 220),
      );
    }
  }

  void _initRandomIndexes() {
    final List<int>? injected = widget._randomIndexes;
    if (injected != null) {
      _randomIndexes.addAll(injected);
      return;
    }
    final Random random = Random.secure();
    final int targetCount = min(3, widget._seedWords.length);
    while (_randomIndexes.length < targetCount) {
      final int pick = random.nextInt(widget._seedWords.length);
      if (!_randomIndexes.contains(pick)) {
        _randomIndexes.add(pick);
      }
    }
    _randomIndexes.sort();
  }

  void _buildChoices() {
    final Random random = Random.secure();
    for (final int idx in _randomIndexes) {
      final String correct = widget._seedWords[idx];
      final Set<String> options = <String>{correct};
      final List<String> pool = List<String>.of(widget._seedWords)
        ..shuffle(random);
      for (final String w in pool) {
        if (options.length >= 4) {
          break;
        }
        options.add(w);
      }
      final List<String> shuffled = options.toList()..shuffle(random);
      _choicesByIndex[idx] = shuffled;
    }
  }

  void _onWordSelected(int wordIndex, String word) {
    if (_verifiedIndexes.contains(wordIndex)) {
      return;
    }
    if (word == widget._seedWords[wordIndex]) {
      setState(() {
        _wrongSelectionByIndex[wordIndex] = null;
        _verifiedIndexes.add(wordIndex);
      });
    } else {
      if (platformCapabilities.isMobile) {
        unawaited(HapticFeedback.heavyImpact());
      }
      setState(() {
        _wrongSelectionByIndex[wordIndex] = word;
      });
      final AnimationController? controller = _shakeControllers[wordIndex];
      if (controller != null) {
        controller.forward(from: 0);
      }
    }
  }

  void _dispatchOnVerifiedOnce() {
    final VoidCallback? onVerified = widget._onVerified;
    if (onVerified == null || _verifiedCallbackDispatched) {
      return;
    }
    if (platformCapabilities.isMobile) {
      unawaited(HapticFeedback.mediumImpact());
    }
    setState(() {
      _verifiedCallbackDispatched = true;
    });
    onVerified();
  }

  void _handleBack(BuildContext context) {
    final VoidCallback? onBack = widget._onBack;
    if (onBack != null) {
      onBack();
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    for (final AnimationController controller in _shakeControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);
    final int doneCount = _verifiedIndexes.length;
    final int totalCount = _randomIndexes.length;
    final bool allVerified = doneCount == totalCount && totalCount > 0;
    final bool hasWrong = _wrongSelectionByIndex.values.any(
      (String? w) => w != null,
    );

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: isCompact
                  ? const EdgeInsets.fromLTRB(16, 44, 16, 24)
                  : const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: SyriusCard(
                  bordered: true,
                  borderRadius: 12,
                  padding: EdgeInsets.fromLTRB(
                    isCompact ? 18 : 28,
                    isCompact ? 20 : 24,
                    isCompact ? 18 : 28,
                    isCompact ? 20 : 26,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _buildHeader(context, tokens, isCompact: isCompact),
                      if (widget._onVerified == null) ...<Widget>[
                        const SizedBox(height: 18),
                        SyriusHorizontalStepper(
                          steps: <String>[
                            context.l10n.seed,
                            context.l10n.confirm,
                            context.l10n.password,
                            context.l10n.ready,
                          ],
                          currentStep: 1,
                        ),
                      ],
                      const SizedBox(height: 18),
                      for (
                        int i = 0;
                        i < _randomIndexes.length;
                        i++
                      ) ...<Widget>[
                        if (i > 0) Divider(height: 1, color: tokens.border),
                        _buildQuizRow(
                          context,
                          tokens,
                          _randomIndexes[i],
                          isCompact: isCompact,
                        ),
                      ],
                      const SizedBox(height: 18),
                      _buildFooter(
                        context,
                        tokens,
                        doneCount: doneCount,
                        totalCount: totalCount,
                        allVerified: allVerified,
                        hasWrong: hasWrong,
                        isCompact: isCompact,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isCompact,
  }) {
    if (isCompact) {
      return Text(
        context.l10n.confirmYourSeed,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: tokens.textPrimary,
        ),
      );
    }

    return Row(
      children: <Widget>[
        SyriusGhostButton(
          key: const Key('confirm_seed_back_button'),
          label: context.l10n.back,
          icon: Icons.chevron_left,
          onPressed: () => _handleBack(context),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            context.l10n.confirmYourSeed,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required int doneCount,
    required int totalCount,
    required bool allVerified,
    required bool hasWrong,
    required bool isCompact,
  }) {
    final String statusText = hasWrong
        ? context.l10n.wordDoesNotMatchTryAgain
        : context.l10n.countOfTotalDone(doneCount, totalCount);
    final TextStyle statusStyle = TextStyle(
      fontSize: 12.5,
      color: hasWrong
          ? tokens.error
          : allVerified
          ? tokens.znnGreen
          : tokens.textMuted,
    );

    final Widget primaryButton = _buildPrimaryButton(
      context,
      allVerified: allVerified,
      expanded: isCompact,
    );

    if (isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(statusText, textAlign: TextAlign.center, style: statusStyle),
          const SizedBox(height: 12),
          primaryButton,
          const SizedBox(height: 10),
          Center(
            child: SyriusGhostButton(
              key: const Key('confirm_seed_back_button'),
              label: context.l10n.back,
              icon: Icons.chevron_left,
              onPressed: () => _handleBack(context),
            ),
          ),
        ],
      );
    }

    return Row(
      children: <Widget>[
        Expanded(child: Text(statusText, style: statusStyle)),
        const SizedBox(width: 12),
        primaryButton,
      ],
    );
  }

  Widget _buildPrimaryButton(
    BuildContext context, {
    required bool allVerified,
    required bool expanded,
  }) {
    if (widget._onVerified != null) {
      if (_verifiedCallbackDispatched) {
        return SyriusGradientButton(
          key: const Key('confirm_seed_continue_button'),
          label: context.l10n.continueText,
          expanded: expanded,
          onPressed: null,
        );
      }
      return SyriusGradientButton(
        key: const Key('confirm_seed_verify_button'),
        label: context.l10n.verify,
        expanded: expanded,
        onPressed: allVerified ? _dispatchOnVerifiedOnce : null,
      );
    }
    return SyriusGradientButton(
      key: const Key('seed_quiz_continue_button'),
      label: context.l10n.continueText,
      expanded: expanded,
      onPressed: allVerified
          ? () {
              NavigationUtils.push(
                context,
                NewWalletPasswordScreen(widget._seedWords),
              );
            }
          : null,
    );
  }

  Widget _buildQuizRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    int wordIndex, {
    required bool isCompact,
  }) {
    final bool verified = _verifiedIndexes.contains(wordIndex);
    final String correctWord = widget._seedWords[wordIndex];
    final String? wrongWord = _wrongSelectionByIndex[wordIndex];
    final List<String> options = _choicesByIndex[wordIndex] ?? const <String>[];
    final AnimationController? shakeController = _shakeControllers[wordIndex];

    final List<Widget> pills = options.map((String word) {
      final bool isCorrectMatch = verified && word == correctWord;
      final bool isWrongMatch = !verified && word == wrongWord;
      final Color bgColor = isCorrectMatch
          ? tokens.successSurface
          : isWrongMatch
          ? tokens.errorSurface
          : tokens.surfaceSubtle;
      final Color borderColor = isCorrectMatch
          ? tokens.znnGreen
          : isWrongMatch
          ? tokens.error
          : tokens.border;
      final Color textColor = isCorrectMatch
          ? tokens.successForeground
          : isWrongMatch
          ? tokens.error
          : verified
          ? tokens.textMuted
          : tokens.textSecondary;

      return Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('confirm_seed_pill_${wordIndex}_$word'),
          onTap: verified ? null : () => _onWordSelected(wordIndex, word),
          borderRadius: BorderRadius.circular(999),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (isCorrectMatch) ...<Widget>[
                  Icon(
                    Icons.check_rounded,
                    size: 13,
                    color: tokens.successForeground,
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  word,
                  style: tokens.monoStyle(
                    fontSize: 12.5,
                    fontWeight: isCorrectMatch
                        ? FontWeight.w600
                        : FontWeight.w400,
                    color: textColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }).toList();

    Widget rowBody = isCompact
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  context.l10n.wordNumber(wordIndex + 1),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                    color: verified ? tokens.znnGreen : tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: pills),
              ],
            ),
          )
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 96,
                  child: Text(
                    context.l10n.wordNumber(wordIndex + 1),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                      color: verified ? tokens.znnGreen : tokens.textPrimary,
                    ),
                  ),
                ),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: pills,
                  ),
                ),
              ],
            ),
          );

    if (shakeController != null) {
      rowBody = AnimatedBuilder(
        animation: shakeController,
        builder: (BuildContext context, Widget? child) {
          final double dx =
              sin(shakeController.value * pi * 4) *
              4 *
              (1 - shakeController.value);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: rowBody,
      );
    }

    return DragTarget<String>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (DragTargetDetails<String> details) {
        _onWordSelected(wordIndex, details.data);
      },
      builder: (_, _, _) => rowBody,
    );
  }
}
