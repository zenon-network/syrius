import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Screen asking the user to confirm specific seed words (Screen 46).
///
/// Supports both single-click quiz pills and drag-and-drop [DragTarget<String>]
/// for full test compatibility.
///
/// When `onVerified` is provided (for example, in the guided deferred backup
/// flow), it is invoked immediately once all spot-checked words verify
/// successfully and the 4-step onboarding stepper is omitted. When omitted,
/// verification unlocks the `Continue` CTA to advance to
/// [NewWalletPasswordScreen].
///
/// When `onBack` is provided, tapping the `Back` button invokes it instead of
/// popping the enclosing route (for example, returning to the reveal step
/// inside `GuidedWalletBackupScreen`).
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

class _ViewState extends State<_View> {
  final List<int> _randomIndexes = <int>[];
  final Map<int, String> _selectedWords = <int, String>{};
  final Map<int, List<String>> _choicesByIndex = <int, List<String>>{};
  bool _hasError = false;
  bool _isSeedVerified = false;
  bool _verifiedCallbackDispatched = false;

  @override
  void initState() {
    super.initState();
    _initRandomIndexes();
    _buildChoices();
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

  void _dispatchOnVerifiedOnce() {
    final VoidCallback? onVerified = widget._onVerified;
    if (onVerified == null || _verifiedCallbackDispatched) {
      return;
    }
    _verifiedCallbackDispatched = true;
    onVerified();
  }

  void _checkSeed() {
    if (_isSeedVerified) {
      return;
    }
    bool allMatch = true;
    for (final int idx in _randomIndexes) {
      if (_selectedWords[idx] != widget._seedWords[idx]) {
        allMatch = false;
        break;
      }
    }
    if (!allMatch) {
      if (platformCapabilities.isMobile) {
        unawaited(HapticFeedback.heavyImpact());
      }
      setState(() {
        _hasError = true;
        _isSeedVerified = false;
        _selectedWords.clear();
      });
      return;
    }
    if (platformCapabilities.isMobile) {
      unawaited(HapticFeedback.mediumImpact());
    }
    setState(() {
      _hasError = false;
      _isSeedVerified = true;
    });
    _dispatchOnVerifiedOnce();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);
    final int answeredCount = _selectedWords.length;

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: isCompact
                  ? const EdgeInsets.fromLTRB(16, 44, 16, 24)
                  : const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 580),
                child: SyriusCard(
                  borderRadius: 14,
                  padding: EdgeInsets.all(isCompact ? 18 : 26),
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
                      const SizedBox(height: 20),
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
                      const SizedBox(height: 20),
                      _buildFooter(
                        context,
                        tokens,
                        answeredCount: answeredCount,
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

  void _handleBack(BuildContext context) {
    final VoidCallback? onBack = widget._onBack;
    if (onBack != null) {
      onBack();
      return;
    }
    Navigator.of(context).pop();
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
              fontSize: 19,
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
    required int answeredCount,
    required bool isCompact,
  }) {
    final String statusText = _hasError
        ? context.l10n.mnemonicIsNotValid
        : context.l10n.countOfTotalDone(answeredCount, _randomIndexes.length);
    final TextStyle statusStyle = TextStyle(
      fontSize: 12.5,
      color: _hasError ? tokens.error : tokens.textMuted,
    );

    if (isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(statusText, textAlign: TextAlign.center, style: statusStyle),
          const SizedBox(height: 12),
          _buildPrimaryButton(context),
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
        _buildPrimaryButton(context),
      ],
    );
  }

  Widget _buildPrimaryButton(BuildContext context) {
    if (_isSeedVerified) {
      final bool alreadyDispatched =
          widget._onVerified != null && _verifiedCallbackDispatched;
      return OnboardingButton(
        key: const Key('confirm_seed_continue_button'),
        text: context.l10n.continueText,
        onPressed: alreadyDispatched
            ? null
            : () {
                if (widget._onVerified != null) {
                  _dispatchOnVerifiedOnce();
                  return;
                }
                NavigationUtils.push(
                  context,
                  NewWalletPasswordScreen(widget._seedWords),
                );
              },
      );
    }
    return OnboardingButton(
      key: const Key('confirm_seed_verify_button'),
      text: context.l10n.verify,
      onPressed: _checkSeed,
    );
  }

  Widget _buildQuizRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    int wordIndex, {
    required bool isCompact,
  }) {
    final String? chosen = _selectedWords[wordIndex];
    final List<String> options = _choicesByIndex[wordIndex] ?? const <String>[];

    final List<Widget> pills = options.map((String word) {
      final bool selected = chosen == word;
      return InkWell(
        key: Key('confirm_seed_pill_${wordIndex}_$word'),
        onTap: () {
          setState(() {
            _hasError = false;
            _selectedWords[wordIndex] = word;
          });
        },
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? tokens.surfaceElevated : tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? tokens.textPrimary : tokens.border,
            ),
          ),
          child: Text(
            word,
            style: tokens.monoStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? tokens.textPrimary : tokens.textSecondary,
            ),
          ),
        ),
      );
    }).toList();

    return DragTarget<String>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (DragTargetDetails<String> details) {
        setState(() {
          _hasError = false;
          _selectedWords[wordIndex] = details.data;
        });
      },
      builder: (_, _, _) {
        if (isCompact) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  context.l10n.wordNumber(wordIndex + 1),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: pills),
              ],
            ),
          );
        }

        return Padding(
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
                    color: tokens.textPrimary,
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
      },
    );
  }
}
