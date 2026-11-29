import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/dump_mnemonic/dump_mnemonic.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Prompts for the wallet password and reveals the mnemonic phrase on screen.
class DumpMnemonicScreen extends StatelessWidget {
  /// Creates a [DumpMnemonicScreen].
  const DumpMnemonicScreen({super.key, this._bloc});

  final DumpMnemonicBloc? _bloc;

  @override
  Widget build(BuildContext context) {
    final DumpMnemonicBloc? injected = _bloc;
    if (injected != null) {
      return BlocProvider<DumpMnemonicBloc>.value(
        value: injected,
        child: const _View(),
      );
    }

    return BlocProvider<DumpMnemonicBloc>(
      create: (_) => DumpMnemonicBloc(),
      child: const _View(),
    );
  }
}

class _View extends StatefulWidget {
  const _View();

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  final TextEditingController _passwordController = TextEditingController();
  final GlobalKey<LoadingButtonState> _continueButtonKey =
      GlobalKey<LoadingButtonState>();

  @override
  Widget build(BuildContext context) {
    final bool isCompact = isCompactOnboardingViewport(context);

    return Scaffold(
      body: BlocConsumer<DumpMnemonicBloc, DumpMnemonicState>(
        listener: (BuildContext context, DumpMnemonicState state) {
          if (state is DumpMnemonicLoading) {
            _continueButtonKey.currentState?.animateForward();
          } else {
            _continueButtonKey.currentState?.animateReverse();
          }
          if (state is DumpMnemonicUnlocked) {
            _passwordController.clear();
          }
        },
        builder: (BuildContext context, DumpMnemonicState state) {
          final bool isLoading = state is DumpMnemonicLoading;
          final bool canSubmit =
              !isLoading && _passwordController.text.isNotEmpty;
          final List<String>? seedWords = state is DumpMnemonicUnlocked
              ? state.seedWords
              : null;
          final String? passwordError = switch (state) {
            DumpMnemonicIncorrectPassword() => context.l10n.incorrectPassword,
            DumpMnemonicFailure(:final String errorMessage) => errorMessage,
            _ => null,
          };

          return SafeArea(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                if (isCompact) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      vertical: 24,
                      horizontal: 20,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: 480,
                          minHeight: (constraints.maxHeight - 48).clamp(
                            0.0,
                            double.infinity,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            if (seedWords == null) ...<Widget>[
                              Text(
                                context.l10n.enterWalletPasswordToDumpMnemonic,
                                textAlign: TextAlign.center,
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineLarge,
                              ),
                              const SizedBox(height: 24),
                              Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 420,
                                  ),
                                  child: PasswordInputField(
                                    controller: _passwordController,
                                    hintText: context.l10n.currentPassword,
                                    onSubmitted: (String value) {
                                      if (canSubmit) {
                                        _submit(context);
                                      }
                                    },
                                    onChanged: (String value) {
                                      if (passwordError != null) {
                                        context.read<DumpMnemonicBloc>().add(
                                          const DumpMnemonicErrorCleared(),
                                        );
                                      }
                                      setState(() {});
                                    },
                                    errorText: passwordError,
                                  ),
                                ),
                              ),
                            ] else
                              CompactSeedWordsGrid(seedWords: seedWords),
                            const SizedBox(height: 24),
                            _buildActionButtons(
                              context,
                              seedWords: seedWords,
                              canSubmit: canSubmit,
                              isCompact: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 24,
                    horizontal: 20,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Visibility(
                        visible: seedWords == null,
                        child: Text(
                          context.l10n.enterWalletPasswordToDumpMnemonic,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                      ),
                      Visibility(
                        visible: seedWords == null,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: PasswordInputField(
                            controller: _passwordController,
                            hintText: context.l10n.currentPassword,
                            onSubmitted: (String value) {
                              if (canSubmit) {
                                _submit(context);
                              }
                            },
                            onChanged: (String value) {
                              if (passwordError != null) {
                                context.read<DumpMnemonicBloc>().add(
                                  const DumpMnemonicErrorCleared(),
                                );
                              }
                              setState(() {});
                            },
                            errorText: passwordError,
                          ),
                        ),
                      ),
                      if (seedWords != null)
                        Expanded(
                          child: SingleChildScrollView(
                            child: Container(
                              alignment: Alignment.center,
                              child: SeedGrid(
                                seedWords,
                                enableSeedInputFields: false,
                              ),
                            ),
                          ),
                        ),
                      _buildActionButtons(
                        context,
                        seedWords: seedWords,
                        canSubmit: canSubmit,
                        isCompact: false,
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildActionButtons(
    BuildContext context, {
    required List<String>? seedWords,
    required bool canSubmit,
    required bool isCompact,
  }) {
    final Widget backOrLockButton = OnboardingButton(
      onPressed: () {
        Navigator.of(context).pop();
      },
      text: seedWords != null ? context.l10n.lock : context.l10n.goBack,
    );

    if (isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          backOrLockButton,
          if (seedWords == null) ...<Widget>[
            const SizedBox(height: 12),
            Center(
              child: LoadingButton(
                key: _continueButtonKey,
                minimumSize: const Size(220, 44),
                onPressed: canSubmit ? () => _submit(context) : null,
                text: context.l10n.continueText,
              ),
            ),
          ],
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        backOrLockButton,
        Visibility(
          visible: seedWords == null,
          child: Row(
            children: <Widget>[
              kSpacingBetweenActionButtons,
              LoadingButton.onboarding(
                onPressed: canSubmit ? () => _submit(context) : null,
                text: context.l10n.continueText,
                key: _continueButtonKey,
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _submit(BuildContext context) {
    context.read<DumpMnemonicBloc>().add(
      DumpMnemonicSubmitted(password: _passwordController.text),
    );
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }
}
