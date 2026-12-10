import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_colors.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/extensions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';
import 'package:zenon_syrius_wallet_flutter/utils/password_strength_utils.dart';

/// Three-segment strength indicator bar for a wallet password.
class PasswordProgressBar extends StatefulWidget {
  /// Creates a [PasswordProgressBar].
  const PasswordProgressBar({
    required this.password,
    required this.passwordKey,
    super.key,
  });

  /// Current password text evaluated for strength.
  final String password;

  /// Form key associated with the password input field.
  final GlobalKey<FormState> passwordKey;

  @override
  State<PasswordProgressBar> createState() => _PasswordProgressBarState();
}

class _PasswordProgressBarState extends State<PasswordProgressBar> {
  final List<Color> _colors = <Color>[
    AppColors.accessWalletContainersGray,
    AppColors.accessWalletContainersGray,
    AppColors.accessWalletContainersGray,
  ];

  @override
  Widget build(BuildContext context) {
    _getBarColors();

    return SizedBox(
      width: kPasswordInputFieldWidth,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: 5,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: _getProgressBars().zip(_getSpacers()),
        ),
      ),
    );
  }

  List<Widget> _getProgressBars() => List<Widget>.generate(
        _colors.length,
        (int index) => _getPasswordProgressBar(_colors[index]),
      );

  List<Widget> _getSpacers() => List<Widget>.generate(
        _colors.length - 1,
        (int index) => _getSpacer(),
      );

  Expanded _getPasswordProgressBar(Color color) {
    return Expanded(
      child: Container(
        height: 5,
        color: color,
      ),
    );
  }

  SizedBox _getSpacer() {
    return const SizedBox(
      width: 10,
    );
  }

  void _getBarColors() {
    final PasswordStrengthTier tier = classifyPasswordStrength(
      widget.password,
      isValid: InputValidators.validatePassword(widget.password) == null,
    );
    switch (tier) {
      case PasswordStrengthTier.empty:
        _colors[0] = AppColors.accessWalletContainersGray;
        _colors[1] = AppColors.accessWalletContainersGray;
        _colors[2] = AppColors.accessWalletContainersGray;
      case PasswordStrengthTier.weak:
        _colors[0] = AppColors.errorColor;
        _colors[1] = AppColors.accessWalletContainersGray;
        _colors[2] = AppColors.accessWalletContainersGray;
      case PasswordStrengthTier.medium:
        _colors[0] = Colors.orange[300]!;
        _colors[1] = Colors.orange[300]!;
        _colors[2] = AppColors.accessWalletContainersGray;
      case PasswordStrengthTier.strong:
        _colors[0] = AppColors.znnColor;
        _colors[1] = AppColors.znnColor;
        _colors[2] = AppColors.znnColor;
    }
  }
}
