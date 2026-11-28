import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/dump_mnemonic/dump_mnemonic.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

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
  bool _obscurePassword = true;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return BlocConsumer<DumpMnemonicBloc, DumpMnemonicState>(
      listener: (BuildContext context, DumpMnemonicState state) {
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

        return PopScope(
          canPop: !isLoading,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SyriusAmbientBackdrop(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: seedWords == null ? 460 : 640,
                    ),
                    child: SyriusCard(
                      padding: const EdgeInsets.all(28),
                      child: seedWords == null
                          ? _buildLockedContent(
                              context,
                              tokens,
                              isLoading: isLoading,
                              canSubmit: canSubmit,
                              passwordError: passwordError,
                            )
                          : _buildUnlockedContent(
                              context,
                              tokens,
                              seedWords: seedWords,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLockedContent(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isLoading,
    required bool canSubmit,
    required String? passwordError,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: SyriusGhostButton(
            label: context.l10n.back,
            icon: Icons.arrow_back_rounded,
            onPressed: isLoading ? null : () => Navigator.of(context).pop(),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          context.l10n.seedPhrase,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.enterWalletPasswordToDumpMnemonic,
          style: TextStyle(
            fontSize: 13,
            color: tokens.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          context.l10n.currentPassword.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _passwordController,
          obscureText: _obscurePassword,
          enabled: !isLoading,
          autofocus: true,
          style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
          onSubmitted: (_) {
            if (canSubmit) {
              _submit(context);
            }
          },
          onChanged: (_) {
            if (passwordError != null) {
              context.read<DumpMnemonicBloc>().add(
                const DumpMnemonicErrorCleared(),
              );
            }
            setState(() {});
          },
          decoration: InputDecoration(
            hintText: context.l10n.currentPassword,
            errorText: passwordError,
            suffixIcon: IconButton(
              splashRadius: 16,
              iconSize: 17,
              color: tokens.textMuted,
              onPressed: isLoading
                  ? null
                  : () => setState(() => _obscurePassword = !_obscurePassword),
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            SyriusPillButton(
              label: context.l10n.cancel,
              onPressed: isLoading ? null : () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: 10),
            SyriusGradientButton(
              label: context.l10n.continueText,
              height: 38,
              isLoading: isLoading,
              onPressed: canSubmit ? () => _submit(context) : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildUnlockedContent(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required List<String> seedWords,
  }) {
    final int columns = seedWords.length <= 12 ? 3 : 4;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              context.l10n.seedPhrase,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(width: 10),
            SyriusStatusBadge(label: context.l10n.wordsCount(seedWords.length)),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: tokens.warningSurface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: tokens.warningBorder),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: tokens.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.shownInClearAnyoneCanAccessFunds,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: tokens.textPrimary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _buildSeedGrid(tokens, seedWords: seedWords, columns: columns),
        const SizedBox(height: 22),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            SyriusPillButton(
              label: context.l10n.copy,
              icon: Icons.copy_rounded,
              onPressed: () {
                ClipboardUtils.copyToClipboard(seedWords.join(' '), context);
              },
            ),
            const SizedBox(width: 10),
            SyriusGradientButton(
              label: context.l10n.lock,
              icon: Icons.lock_outline_rounded,
              height: 38,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSeedGrid(
    SyriusThemeTokens tokens, {
    required List<String> seedWords,
    required int columns,
  }) {
    final int rowCount = (seedWords.length + columns - 1) ~/ columns;
    return Column(
      children: List<Widget>.generate(rowCount, (int row) {
        return Padding(
          padding: EdgeInsets.only(bottom: row < rowCount - 1 ? 8 : 0),
          child: Row(
            children: List<Widget>.generate(columns, (int col) {
              final int index = row * columns + col;
              if (index >= seedWords.length) {
                return const Expanded(child: SizedBox.shrink());
              }
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: col < columns - 1 ? 8 : 0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 22,
                          child: Text(
                            '${index + 1}.',
                            style: tokens.monoStyle(
                              fontSize: 11.5,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            seedWords[index],
                            overflow: TextOverflow.ellipsis,
                            style: tokens.monoStyle(
                              fontWeight: FontWeight.w500,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        );
      }),
    );
  }

  void _submit(BuildContext context) {
    context.read<DumpMnemonicBloc>().add(
      DumpMnemonicSubmitted(password: _passwordController.text),
    );
  }
}
