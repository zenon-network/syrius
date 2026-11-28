import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Deploy step for registering a pillar.
class DeployPillarStep extends StatefulWidget {
  /// Creates a [DeployPillarStep].
  const DeployPillarStep({
    required this.onDeployDone,
    this.onDeployDoneWithName,
    this.onDeployDoneWithBlock,
    this.onBackPressed,
    super.key,
  });

  /// Called when deployment completes.
  final VoidCallback onDeployDone;

  /// Optional callback invoked with the registered Pillar's name when
  /// deployment completes.
  final ValueChanged<String>? onDeployDoneWithName;

  /// Optional callback invoked with the published account block when
  /// deployment completes.
  final ValueChanged<AccountBlockTemplate>? onDeployDoneWithBlock;

  /// Optional callback to return to the previous step.
  final VoidCallback? onBackPressed;

  @override
  State<DeployPillarStep> createState() => _DeployPillarStepState();
}

class _DeployPillarStepState extends State<DeployPillarStep> {
  final TextEditingController _pillarNameController = TextEditingController();
  final TextEditingController _pillarRewardAddressController =
      TextEditingController();
  final TextEditingController _pillarMomentumController =
      TextEditingController();

  final ValueNotifier<double> _momentumRewardPercentage = ValueNotifier<double>(
    0,
  );
  final ValueNotifier<double> _delegateRewardPercentage = ValueNotifier<double>(
    0,
  );

  String? _submittedPillarName;
  Timer? _nameCheckDebounce;
  int _nameCheckToken = 0;
  bool _checkingName = false;
  bool? _nameAvailable;
  String _lastCheckedName = '';

  String? get _pillarNameError =>
      Validations.pillarName(_pillarNameController.text);

  String? get _pillarRewardAddressError => InputValidators.checkAddress(
    _pillarRewardAddressController.text,
    l10n: context.l10n,
  );

  String? get _pillarMomentumError =>
      InputValidators.validatePillarMomentumAddress(
        _pillarMomentumController.text,
        l10n: context.l10n,
      );

  @override
  void initState() {
    super.initState();
    _pillarRewardAddressController.text = kSelectedAddress!;
    _pillarNameController.addListener(_onPillarNameChanged);
  }

  @override
  void dispose() {
    _nameCheckDebounce?.cancel();
    _pillarNameController.removeListener(_onPillarNameChanged);
    _pillarNameController.dispose();
    _pillarRewardAddressController.dispose();
    _pillarMomentumController.dispose();
    _momentumRewardPercentage.dispose();
    _delegateRewardPercentage.dispose();
    super.dispose();
  }

  void _onPillarNameChanged() {
    final String name = _pillarNameController.text.trim();
    _nameCheckDebounce?.cancel();
    if (name.isEmpty || Validations.pillarName(name) != null) {
      if (_checkingName ||
          _nameAvailable != null ||
          _lastCheckedName.isNotEmpty) {
        setState(() {
          _checkingName = false;
          _nameAvailable = null;
          _lastCheckedName = '';
        });
      }
      return;
    }
    if (name == _lastCheckedName && !_checkingName) {
      return;
    }
    final int token = ++_nameCheckToken;
    setState(() {
      _checkingName = true;
      _nameAvailable = null;
    });
    _nameCheckDebounce = Timer(const Duration(milliseconds: 280), () async {
      final Zenon? client = zenon;
      if (client == null) {
        if (mounted && token == _nameCheckToken) {
          setState(() => _checkingName = false);
        }
        return;
      }
      try {
        final bool available = await client.embedded.pillar
            .checkNameAvailability(name);
        if (mounted && token == _nameCheckToken) {
          setState(() {
            _checkingName = false;
            _nameAvailable = available;
            _lastCheckedName = name;
          });
        }
      } on Object {
        if (mounted && token == _nameCheckToken) {
          setState(() {
            _checkingName = false;
            _nameAvailable = null;
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<DeployPillarBloc, DeployPillarState>(
      listener: (_, DeployPillarState state) => _onDeployStateChanged(state),
      builder: (BuildContext context, DeployPillarState deployState) {
        final bool submitting = deployState is DeployPillarLoading;
        return ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            _pillarNameController,
            _pillarMomentumController,
            _pillarRewardAddressController,
          ]),
          builder: (_, _) => _buildBody(context, submitting: submitting),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, {required bool submitting}) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildTextFields(context, tokens),
        const SizedBox(height: 18),
        Text(
          context.l10n.rewardSharing.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 8),
        PillarRewardSliders(
          delegateRewardPercentage: _delegateRewardPercentage,
          momentumRewardPercentage: _momentumRewardPercentage,
        ),
        const SizedBox(height: 22),
        Row(
          children: <Widget>[
            if (widget.onBackPressed != null) ...<Widget>[
              SyriusPillButton(
                label: context.l10n.back,
                height: 38,
                onPressed: submitting ? null : widget.onBackPressed,
              ),
              const SizedBox(width: 10),
            ],
            KeyedSubtree(
              key: const Key('pillar_register_button'),
              child: SyriusGradientButton(
                label: context.l10n.register,
                height: 38,
                isLoading: submitting,
                onPressed: _isInputValid() && !submitting
                    ? _onDeployPressed
                    : null,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTextFields(BuildContext context, SyriusThemeTokens tokens) {
    final String nameText = _pillarNameController.text;
    final String? nameError = nameText.isNotEmpty
        ? (_pillarNameError ??
              (_nameAvailable == false
                  ? context.l10n.pillarNameAlreadyExists
                  : null))
        : null;
    final bool rewardIsThisAddress =
        _pillarRewardAddressController.text.trim() == kSelectedAddress;

    final String nameCaption = _nameAvailable == true
        ? context.l10n.lettersNumbersThreeToFortyFree
        : context.l10n.lettersNumbersThreeToForty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.pillarName.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('pillar_name_field'),
          controller: _pillarNameController,
          style: TextStyle(fontSize: 14, color: tokens.textPrimary),
          decoration: _fieldDecoration(
            tokens,
            hintText: context.l10n.pillarName,
            errorText: nameError,
            suffixIcon: _checkingName
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: tokens.textMuted,
                      ),
                    ),
                  )
                : _nameAvailable == true
                ? Icon(Icons.check_rounded, size: 17, color: tokens.znnGreen)
                : _nameAvailable == false
                ? Icon(Icons.close_rounded, size: 17, color: tokens.error)
                : null,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          nameCaption,
          style: TextStyle(
            fontSize: 12,
            color: _nameAvailable == true ? tokens.znnGreen : tokens.textMuted,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          context.l10n.pillarProducerAddress.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('pillar_producer_address_field'),
          controller: _pillarMomentumController,
          style: tokens.monoStyle(color: tokens.textPrimary),
          decoration: _fieldDecoration(
            tokens,
            hintText: context.l10n.pillarProducerAddress,
            errorText: _pillarMomentumController.text.isNotEmpty
                ? _pillarMomentumError
                : null,
            suffixIcon: IconButton(
              tooltip: context.l10n.addresses,
              iconSize: 17,
              color: tokens.textSecondary,
              onPressed: () => unawaited(
                _openContactsPicker(context, _pillarMomentumController),
              ),
              icon: const Icon(Icons.menu_book_outlined),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.l10n.pillarProducerAddressDifferentSeed,
          style: TextStyle(fontSize: 12, color: tokens.textMuted),
        ),
        const SizedBox(height: 16),
        Text(
          context.l10n.pillarRewardAddress.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('pillar_reward_address_field'),
          controller: _pillarRewardAddressController,
          style: tokens.monoStyle(color: tokens.textPrimary),
          decoration: _fieldDecoration(
            tokens,
            hintText: context.l10n.pillarRewardAddress,
            errorText: _pillarRewardAddressController.text.isNotEmpty
                ? _pillarRewardAddressError
                : null,
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () {
                      final String? selected = kSelectedAddress;
                      if (selected != null) {
                        _pillarRewardAddressController.text = selected;
                      }
                    },
                    child: SyriusStatusBadge(
                      label: context.l10n.thisAddress,
                      tone: rewardIsThisAddress
                          ? SyriusBadgeTone.success
                          : SyriusBadgeTone.neutral,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.l10n.addressToCollectRewards,
          style: TextStyle(fontSize: 12, color: tokens.textMuted),
        ),
      ],
    );
  }

  InputDecoration _fieldDecoration(
    SyriusThemeTokens tokens, {
    required String hintText,
    String? errorText,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: tokens.surfaceElevated,
      hintText: hintText,
      hintStyle: TextStyle(fontSize: 13, color: tokens.textMuted),
      errorText: errorText,
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: tokens.borderStrong),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: tokens.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: tokens.error),
      ),
    );
  }

  Future<void> _openContactsPicker(
    BuildContext context,
    TextEditingController targetController,
  ) async {
    Map<String, String> contacts = const <String, String>{};
    try {
      contacts = Provider.of<AppUiPreferencesNotifier>(
        context,
        listen: false,
      ).contacts;
    } on ProviderNotFoundException {
      contacts = const <String, String>{};
    }

    await showSyriusBlurredDialog<void>(
      context: context,
      maxWidth: 440,
      builder: (BuildContext dialogContext) {
        final SyriusThemeTokens tokens = dialogContext.syriusTheme;
        return SyriusModalShell(
          title: dialogContext.l10n.addresses,
          child: contacts.isEmpty
              ? SyriusEmptyState(
                  message: dialogContext.l10n.noneYet,
                  compact: true,
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: contacts.entries.map((MapEntry<String, String> e) {
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        e.value,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: tokens.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        e.key,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.monoStyle(
                          fontSize: 12,
                          color: tokens.textMuted,
                        ),
                      ),
                      onTap: () {
                        targetController.text = e.key;
                        Navigator.of(dialogContext).pop();
                      },
                    );
                  }).toList(),
                ),
        );
      },
    );
  }

  void _onDeployStateChanged(DeployPillarState state) {
    if (state is DeployPillarDone) {
      final String registeredName =
          _submittedPillarName ?? _pillarNameController.text;
      _submittedPillarName = null;
      _pillarNameController.clear();
      _pillarRewardAddressController.clear();
      _pillarMomentumController.clear();
      widget.onDeployDoneWithBlock?.call(state.accountBlock);
      widget.onDeployDoneWithName?.call(registeredName);
      widget.onDeployDone();
    } else if (state is DeployPillarFailure) {
      _submittedPillarName = null;
      unawaited(
        NotificationUtils.sendNotificationError(
          state.exception,
          context.l10n.errorDeployingPillar,
        ),
      );
    }
  }

  bool _isInputValid() =>
      _pillarNameError == null &&
      _nameAvailable != false &&
      _pillarRewardAddressError == null &&
      _pillarMomentumError == null &&
      isValidPillarRewardPercentage(_momentumRewardPercentage.value.toInt()) &&
      isValidPillarRewardPercentage(_delegateRewardPercentage.value.toInt());

  void _onDeployPressed() {
    final String pillarName = _pillarNameController.text;
    _submittedPillarName = pillarName;
    context.read<DeployPillarBloc>().add(
      DeployPillarRequested(
        pillarName: pillarName,
        rewardAddress: Address.parse(_pillarRewardAddressController.text),
        blockProducingAddress: Address.parse(_pillarMomentumController.text),
        giveBlockRewardPercentage: _momentumRewardPercentage.value.toInt(),
        giveDelegateRewardPercentage: _delegateRewardPercentage.value.toInt(),
      ),
    );
  }
}
