import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Formats a compact relative age string (e.g. `5 min`, `3 h`, `2 d`) for
/// [timestampMs] relative to [nowMs].
String formatMobileRelativeAge(
  BuildContext context,
  int timestampMs, {
  int? nowMs,
}) {
  final int diffMs =
      (nowMs ?? DateTime.now().millisecondsSinceEpoch) - timestampMs;
  final int minutes = diffMs ~/ Duration.millisecondsPerMinute;
  if (minutes < 1) {
    return context.l10n.now;
  }
  final int hours = diffMs ~/ Duration.millisecondsPerHour;
  if (hours < 1) {
    return '$minutes min';
  }
  final int days = diffMs ~/ Duration.millisecondsPerDay;
  if (days < 1) {
    return '$hours h';
  }
  return context.l10n.daysShortCount(days);
}

/// Opens a touch-first mobile bottom sheet for picking or managing saved
/// address-book contacts.
///
/// Returns the selected Bech32 address when [pickerMode] is `true`, or `null`
/// if dismissed.
Future<String?> showMobileContactsSheet({
  required BuildContext context,
  bool pickerMode = false,
}) {
  final SyriusThemeTokens tokens = context.syriusTheme;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: tokens.surface,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      side: BorderSide(color: tokens.border),
    ),
    builder: (BuildContext sheetContext) {
      return SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.borderStrong,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: MobileContactsSection(
                    pickerMode: pickerMode,
                    onContactPicked: pickerMode
                        ? (String addr) => Navigator.of(sheetContext).pop(addr)
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Opens a dialog to add a new contact or edit an existing contact in
/// [AppUiPreferencesNotifier].
Future<bool?> showMobileContactEditorDialog({
  required BuildContext context,
  required AppUiPreferencesNotifier uiPrefs,
  String? initialAddress,
  String? initialName,
}) {
  return showSyriusBlurredDialog<bool>(
    context: context,
    maxWidth: 440,
    builder: (_) => _MobileContactEditorDialog(
      uiPrefs: uiPrefs,
      initialAddress: initialAddress,
      initialName: initialName,
    ),
  );
}

/// Reusable mobile address-book contacts list supporting Add, Edit, Delete,
/// Copy, and optional single-tap selection ([pickerMode]).
class MobileContactsSection extends StatelessWidget {
  /// Creates a [MobileContactsSection].
  const MobileContactsSection({
    this.pickerMode = false,
    this.onContactPicked,
    super.key,
  });

  /// Whether tapping a contact row selects and returns its address.
  final bool pickerMode;

  /// Invoked when a contact is tapped in [pickerMode].
  final ValueChanged<String>? onContactPicked;

  Future<void> _copyAddress(BuildContext context, String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(context.l10n.addressCopied)));
  }

  Future<void> _confirmDelete(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs, {
    required String address,
    required String name,
  }) async {
    final bool? confirmed = await showSyriusConfirmDialog(
      context: context,
      title: context.l10n.delete,
      description: '$name\n${WalletUtils.shortenAddress(address)}',
      confirmLabel: context.l10n.delete,
      destructive: true,
    );
    if ((confirmed ?? false) && context.mounted) {
      await uiPrefs.removeContact(address);
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final List<MapEntry<String, String>> entries =
        uiPrefs.contacts.entries.toList()..sort(
          (MapEntry<String, String> a, MapEntry<String, String> b) =>
              a.value.toLowerCase().compareTo(b.value.toLowerCase()),
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      context.l10n.contacts,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SyriusStatusBadge(label: '${entries.length}'),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SyriusPillButton(
              key: const Key('mobile_contacts_add_button'),
              label: context.l10n.addContact,
              icon: Icons.add_rounded,
              compact: true,
              onPressed: () => unawaited(
                showMobileContactEditorDialog(
                  context: context,
                  uiPrefs: uiPrefs,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const SyriusDivider(),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
            child: Text(
              context.l10n.noneYet,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: tokens.textMuted),
            ),
          )
        else
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SyriusDivider(),
              itemBuilder: (BuildContext context, int index) {
                final MapEntry<String, String> entry = entries[index];
                final int? lastUsedMs = uiPrefs.lastUsedTimestampFor(entry.key);
                final String ageStr = lastUsedMs != null
                    ? formatMobileRelativeAge(context, lastUsedMs)
                    : '';
                final String subtitle = lastUsedMs != null
                    ? '${WalletUtils.shortenAddress(entry.key)} · '
                          '${context.l10n.lastSentAgo(ageStr)}'
                    : WalletUtils.shortenAddress(entry.key);
                return ListTile(
                  key: Key('mobile_contact_item_${entry.key}'),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  title: Text(
                    entry.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.monoStyle(
                      fontSize: 11.5,
                      color: tokens.textMuted,
                    ),
                  ),
                  trailing: pickerMode
                      ? Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: tokens.textMuted,
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            IconButton(
                              key: Key('mobile_contact_copy_${entry.key}'),
                              tooltip: context.l10n.copyAddress,
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              color: tokens.textSecondary,
                              onPressed: () =>
                                  unawaited(_copyAddress(context, entry.key)),
                              icon: const Icon(Icons.copy_rounded),
                            ),
                            IconButton(
                              key: Key('mobile_contact_edit_${entry.key}'),
                              tooltip: context.l10n.editContact,
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              color: tokens.textSecondary,
                              onPressed: () => unawaited(
                                showMobileContactEditorDialog(
                                  context: context,
                                  uiPrefs: uiPrefs,
                                  initialAddress: entry.key,
                                  initialName: entry.value,
                                ),
                              ),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              key: Key('mobile_contact_delete_${entry.key}'),
                              tooltip: context.l10n.delete,
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              color: tokens.error,
                              onPressed: () => unawaited(
                                _confirmDelete(
                                  context,
                                  uiPrefs,
                                  address: entry.key,
                                  name: entry.value,
                                ),
                              ),
                              icon: const Icon(Icons.delete_outline_rounded),
                            ),
                          ],
                        ),
                  onTap: pickerMode && onContactPicked != null
                      ? () => onContactPicked!(entry.key)
                      : () => unawaited(_copyAddress(context, entry.key)),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _MobileContactEditorDialog extends StatefulWidget {
  const _MobileContactEditorDialog({
    required this.uiPrefs,
    this.initialAddress,
    this.initialName,
  });

  final AppUiPreferencesNotifier uiPrefs;
  final String? initialAddress;
  final String? initialName;

  @override
  State<_MobileContactEditorDialog> createState() =>
      _MobileContactEditorDialogState();
}

class _MobileContactEditorDialogState
    extends State<_MobileContactEditorDialog> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.initialName ?? '',
  );
  late final TextEditingController _addressController = TextEditingController(
    text: widget.initialAddress ?? '',
  );
  bool _saving = false;
  String? _submitError;

  bool get _isEditing =>
      widget.initialAddress != null && widget.initialAddress!.trim().isNotEmpty;

  @override
  void dispose() {
    _nameController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final String name = _nameController.text.trim();
    final String address = _addressController.text.trim();
    if (name.isEmpty || name.length > kAddressLabelMaxLength) {
      return;
    }
    if (InputValidators.checkAddress(address, l10n: context.l10n) != null) {
      return;
    }
    final String original = widget.initialAddress?.trim() ?? '';
    if ((!_isEditing || address != original) &&
        widget.uiPrefs.contacts.containsKey(address)) {
      setState(() => _submitError = context.l10n.addressAlreadyInContacts);
      return;
    }

    setState(() {
      _saving = true;
      _submitError = null;
    });
    final bool ok = _isEditing
        ? await widget.uiPrefs.replaceContact(
            originalAddress: original,
            newAddress: address,
            name: name,
          )
        : await widget.uiPrefs.saveContact(address, name);
    if (!mounted) {
      return;
    }
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _submitError = context.l10n.addressAlreadyInContacts;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String name = _nameController.text.trim();
    final String address = _addressController.text.trim();
    final String? nameError =
        name.isNotEmpty && name.length > kAddressLabelMaxLength
        ? context.l10n.labelHasTooManyCharacters(kAddressLabelMaxLength)
        : null;
    final String? addressError = address.isNotEmpty
        ? InputValidators.checkAddress(address, l10n: context.l10n)
        : null;
    final bool canSave =
        !_saving &&
        name.isNotEmpty &&
        nameError == null &&
        address.isNotEmpty &&
        addressError == null;

    return SyriusModalShell(
      title: _isEditing ? context.l10n.editContact : context.l10n.addContact,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
        ),
        SyriusGradientButton(
          key: const Key('mobile_contact_save_button'),
          label: context.l10n.save,
          height: 36,
          isLoading: _saving,
          onPressed: canSave ? () => unawaited(_save()) : null,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.l10n.name.toUpperCase(),
            style: tokens.microLabelStyle(),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const Key('mobile_contact_name_field'),
            controller: _nameController,
            onChanged: (_) => setState(() => _submitError = null),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.name,
              errorText: nameError,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.address.toUpperCase(),
            style: tokens.microLabelStyle(),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const Key('mobile_contact_address_field'),
            controller: _addressController,
            style: tokens.monoStyle(fontSize: 12.5, color: tokens.textPrimary),
            onChanged: (_) => setState(() => _submitError = null),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.enterAddress,
              errorText: _submitError ?? addressError,
              errorMaxLines: 2,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
