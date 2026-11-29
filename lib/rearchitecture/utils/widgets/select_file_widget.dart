import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:dotted_border/dotted_border.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

/// Allows the user to select a file either by clicking to browse or by
/// dragging and dropping a file onto the widget on desktop platforms.
class SelectFileWidget extends StatefulWidget {
  /// Creates a [SelectFileWidget].
  const SelectFileWidget({
    required this._onPathFoundCallback,
    this._fileExtension,
    this._textStyle,
    this._title,
    this._subtitle,
    this._onClearedCallback,
    super.key,
  });

  final void Function(String) _onPathFoundCallback;
  final String? _fileExtension;
  final TextStyle? _textStyle;
  final String? _title;
  final String? _subtitle;
  final VoidCallback? _onClearedCallback;

  @override
  SelectFileWidgetState createState() => SelectFileWidgetState();
}

/// State for [SelectFileWidget], exposing [resetMessageToUser] to clear the
/// displayed file path.
class SelectFileWidgetState extends State<SelectFileWidget> {
  bool _browseButtonHover = false;
  bool _dragging = false;
  String? _selectedFilePath;

  @override
  Widget build(BuildContext context) {
    final PlatformCapabilities caps = platformCapabilities;
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool hasFile = _selectedFilePath != null;
    final Color borderColor = _dragging || _browseButtonHover
        ? tokens.znnGreen
        : hasFile
        ? tokens.znnGreen.withValues(alpha: 0.7)
        : tokens.borderStrong;
    final Color backgroundColor = _dragging
        ? tokens.znnGreen.withValues(alpha: 0.1)
        : _browseButtonHover
        ? tokens.surfaceElevated
        : tokens.surfaceSubtle;

    final Widget pickerBody = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _browseButtonHover = true),
      onExit: (_) => setState(() => _browseButtonHover = false),
      child: GestureDetector(
        onTap: () => unawaited(_pickFile(context)),
        child: DottedBorder(
          options: RoundedRectDottedBorderOptions(
            color: borderColor,
            strokeWidth: 1.5,
            dashPattern: const <double>[6, 4],
            radius: const Radius.circular(12),
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(12),
            ),
            child: hasFile
                ? _buildSelectedFileContent(context, tokens)
                : _buildEmptyPromptContent(context, tokens, caps: caps),
          ),
        ),
      ),
    );

    if (!caps.supportsSystemFileDrop) {
      return pickerBody;
    }

    return DropTarget(
      onDragDone: (DropDoneDetails detail) {
        setState(() {
          _dragging = false;
        });
        if (detail.files.isEmpty) {
          return;
        }
        // Do not gate on the file name here: a valid keystore may carry any
        // extension (or none), and an invalid file is rejected with a visible
        // error when it is parsed at decrypt time (see issue #136).
        final String walletFilePath = detail.files.first.path;
        setState(() {
          _selectedFilePath = walletFilePath;
        });
        widget._onPathFoundCallback(walletFilePath);
      },
      onDragEntered: (DropEventDetails detail) {
        setState(() {
          _dragging = true;
        });
      },
      onDragExited: (DropEventDetails detail) {
        setState(() {
          _dragging = false;
        });
      },
      child: pickerBody,
    );
  }

  Widget _buildEmptyPromptContent(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required PlatformCapabilities caps,
  }) {
    final String prompt =
        widget._title ??
        (caps.supportsSystemFileDrop
            ? context.l10n.clickToBrowseOrDragAndDropFile
            : context.l10n.tapToSelectFile);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(
          Icons.description_outlined,
          size: 26,
          color: _dragging || _browseButtonHover
              ? tokens.znnGreen
              : tokens.textMuted,
        ),
        const SizedBox(height: 8),
        Text(
          prompt,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          softWrap: true,
          textAlign: TextAlign.center,
          style:
              widget._textStyle ??
              TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
        ),
        if (widget._subtitle != null &&
            widget._subtitle!.isNotEmpty) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            widget._subtitle!,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: tokens.textMuted),
          ),
        ],
      ],
    );
  }

  Widget _buildSelectedFileContent(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Row(
      children: <Widget>[
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: tokens.successSurface,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            Icons.description_outlined,
            size: 18,
            color: tokens.successForeground,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            _selectedFilePath!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            softWrap: true,
            style:
                widget._textStyle ??
                tokens.monoStyle(fontSize: 12.5, color: tokens.textPrimary),
          ),
        ),
        if (widget._onClearedCallback != null) ...<Widget>[
          const SizedBox(width: 8),
          Tooltip(
            message: context.l10n.clear,
            child: InkWell(
              onTap: () {
                resetMessageToUser();
                widget._onClearedCallback?.call();
              },
              borderRadius: BorderRadius.circular(999),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: tokens.surfaceElevated,
                  shape: BoxShape.circle,
                  border: Border.all(color: tokens.border),
                ),
                child: Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _pickFile(BuildContext context) async {
    final PlatformCapabilities caps = platformCapabilities;
    final String fileLabel = context.l10n.file;
    final String? initialDirectory = caps.isDesktop
        ? (await getApplicationDocumentsDirectory()).path
        : null;
    final List<XTypeGroup> typeGroups = widget._fileExtension != null
        ? <XTypeGroup>[
            XTypeGroup(
              label: fileLabel,
              extensions: <String>[widget._fileExtension!],
            ),
          ]
        : const <XTypeGroup>[];
    final XFile? selectedFile = await openFile(
      acceptedTypeGroups: typeGroups,
      initialDirectory: initialDirectory,
    );
    if (!mounted || selectedFile == null) {
      return;
    }
    setState(() {
      _selectedFilePath = selectedFile.path;
    });
    widget._onPathFoundCallback(selectedFile.path);
  }

  /// Resets the displayed file path back to the initial prompt message.
  void resetMessageToUser() => setState(() {
    _selectedFilePath = null;
  });
}
