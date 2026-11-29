import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart' show Mnemonic;

/// Responsive themed grid of mnemonic seed words supporting both clean
/// read-only display (New Wallet / Dump Mnemonic) and interactive editing.
class SeedGrid extends StatefulWidget {
  /// Creates a [SeedGrid].
  const SeedGrid(
    this.seedWords, {
    this.isContinueButtonDisabled = false,
    this.enableSeedInputFields = true,
    this.onTextFieldChangedCallback,
    this.obscureWords = false,
    super.key,
  });

  /// Initial list of mnemonic seed words displayed in the grid.
  final List<String> seedWords;

  /// Initial disabled state for the parent flow's continue button.
  final bool isContinueButtonDisabled;

  /// Whether the individual seed word fields accept user input.
  final bool enableSeedInputFields;

  /// Optional callback invoked whenever any seed word field changes.
  final VoidCallback? onTextFieldChangedCallback;

  /// When `true` in read-only mode, hides word text until hovered or toggled.
  final bool obscureWords;

  @override
  State<SeedGrid> createState() => SeedGridState();
}

/// State object for [SeedGrid] providing access to the displayed/edited words.
class SeedGridState extends State<SeedGrid> {
  final List<SeedGridElement> _seedGridElements = <SeedGridElement>[];
  List<TextEditingController> _controllers = <TextEditingController>[];
  List<FocusNode> _focusNodes = <FocusNode>[];

  int? _hoveredIndex;
  bool _seedError = false;

  /// Whether the parent continue action should remain disabled due to invalid
  /// seed words.
  bool? continueButtonDisabled;

  Map<Type, Action<Intent>>? _actionMap;
  Map<LogicalKeySet, Intent>? _shortcutMap;

  @override
  void initState() {
    super.initState();
    _rebuildStateForWords(widget.seedWords);
    continueButtonDisabled = widget.isContinueButtonDisabled;
    _actionMap = <Type, Action<Intent>>{
      ActivateIntent: CallbackAction<Intent>(
        onInvoke: (Intent intent) => _changeFocusToNextNode(),
      ),
    };
    _shortcutMap = <LogicalKeySet, Intent>{
      LogicalKeySet(LogicalKeyboardKey.tab): const ActivateIntent(),
    };
  }

  @override
  void didUpdateWidget(covariant SeedGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enableSeedInputFields &&
        !_listsEqual(oldWidget.seedWords, widget.seedWords)) {
      _rebuildStateForWords(widget.seedWords);
    }
  }

  bool _listsEqual(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  void _rebuildStateForWords(List<String> words) {
    _disposeControllersAndFocusNodes();
    _seedGridElements.clear();
    _controllers = <TextEditingController>[];
    _focusNodes = <FocusNode>[];
    for (final String word in words) {
      _seedGridElements.add(
        SeedGridElement(
          word: word,
          isValid: Mnemonic.isValidWord(word),
          isShown: !widget.obscureWords,
        ),
      );
      _controllers.add(TextEditingController(text: word));
      _focusNodes.add(FocusNode());
    }
  }

  void _disposeControllersAndFocusNodes() {
    for (final TextEditingController controller in _controllers) {
      controller.dispose();
    }
    for (final FocusNode focusNode in _focusNodes) {
      focusNode.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 560;
        final int columns = _columnCountFor(
          wordCount: _seedGridElements.length,
          availableWidth: availableWidth,
        );
        final int rowCount = (_seedGridElements.length / columns).ceil();

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: List<Widget>.generate(rowCount, (int rowIndex) {
            final int start = rowIndex * columns;
            return Padding(
              padding: EdgeInsets.only(bottom: rowIndex < rowCount - 1 ? 8 : 0),
              child: Row(
                children: List<Widget>.generate(columns, (int colIndex) {
                  final int index = start + colIndex;
                  final Widget cell = index < _seedGridElements.length
                      ? (widget.enableSeedInputFields
                            ? _buildEditableCell(context, tokens, index)
                            : _buildReadOnlyCell(context, tokens, index))
                      : const SizedBox.shrink();
                  return Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: colIndex < columns - 1 ? 8 : 0,
                      ),
                      child: cell,
                    ),
                  );
                }),
              ),
            );
          }),
        );
      },
    );
  }

  int _columnCountFor({
    required int wordCount,
    required double availableWidth,
  }) {
    if (availableWidth < 360) {
      return 2;
    }
    if (wordCount <= 12) {
      return 3;
    }
    return availableWidth >= 500 ? 4 : 3;
  }

  Widget _buildReadOnlyCell(
    BuildContext context,
    SyriusThemeTokens tokens,
    int index,
  ) {
    final SeedGridElement element = _seedGridElements[index];
    final bool isHovered = _hoveredIndex == index;
    final bool visible = !widget.obscureWords || element.isShown || isHovered;

    return MouseRegion(
      cursor: widget.obscureWords
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hoveredIndex = index),
      onExit: (_) => setState(() => _hoveredIndex = null),
      child: GestureDetector(
        onTap: widget.obscureWords
            ? () {
                setState(() {
                  element.isShown = !element.isShown;
                });
              }
            : null,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: isHovered ? tokens.surfaceElevated : tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isHovered ? tokens.borderStrong : tokens.border,
            ),
          ),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 22,
                child: Text(
                  '${index + 1}',
                  style: tokens.monoStyle(
                    fontSize: 11,
                    color: tokens.textMuted,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  visible ? element.word : '••••••',
                  overflow: TextOverflow.ellipsis,
                  style: tokens.monoStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: visible ? tokens.textPrimary : tokens.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEditableCell(
    BuildContext context,
    SyriusThemeTokens tokens,
    int index,
  ) {
    final SeedGridElement element = _seedGridElements[index];
    final TextEditingController controller = _controllers[index];
    final Color statusColor = _indicatorColor(tokens, element.word);

    return FocusableActionDetector(
      actions: _actionMap,
      shortcuts: _shortcutMap,
      onShowHoverHighlight: (bool hovering) {
        setState(() {
          _hoveredIndex = hovering ? index : null;
        });
      },
      child: Container(
        height: 38,
        padding: const EdgeInsets.only(left: 10, right: 6),
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: statusColor),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 22,
              child: Text(
                '${index + 1}',
                style: tokens.monoStyle(
                  fontSize: 11,
                  color: element.isValid ? tokens.znnGreen : tokens.textMuted,
                ),
              ),
            ),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: _focusNodes[index],
                cursorColor: tokens.znnGreen,
                inputFormatters: <TextInputFormatter>[
                  LengthLimitingTextInputFormatter(12),
                ],
                style: tokens.monoStyle(
                  fontSize: 12.5,
                  color: tokens.textPrimary,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                  filled: false,
                ),
                onChanged: (String text) {
                  final String trimmed = text.trim();
                  element
                    ..word = trimmed
                    ..isValid = Mnemonic.isValidWord(trimmed);
                  _checkIfSeedIsValid();
                  widget.onTextFieldChangedCallback?.call();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _indicatorColor(SyriusThemeTokens tokens, String seedValue) {
    if (Mnemonic.isValidWord(seedValue)) {
      return tokens.znnGreen;
    }
    if (seedValue.isNotEmpty || _seedError) {
      return tokens.error;
    }
    return tokens.border;
  }

  /// Returns the validation status indicator color for [seedValue].
  Color getIndicatorColor(String seedValue) {
    return _indicatorColor(context.syriusTheme, seedValue);
  }

  void _checkIfSeedIsValid() {
    final bool hasInvalid = _seedGridElements.any(
      (SeedGridElement element) => !element.isValid,
    );
    setState(() {
      _seedError = hasInvalid;
      continueButtonDisabled = hasInvalid;
    });
  }

  /// Replaces the displayed seed words with [newSeed].
  void changedSeed(List<String> newSeed) {
    setState(() {
      _rebuildStateForWords(newSeed);
      _seedError = false;
      continueButtonDisabled = false;
    });
  }

  /// Returns the current list of entered seed words.
  List<String> get getSeedWords =>
      _seedGridElements.map((SeedGridElement e) => e.word).toList();

  /// Returns the current seed words joined by spaces.
  String get getSeed => getSeedWords.join(' ');

  void _changeFocusToNextNode() {
    if (_focusNodes.isEmpty) {
      return;
    }
    final int indexOfFocusedNode = _focusNodes.indexWhere(
      (FocusNode node) => node.hasFocus,
    );
    if (indexOfFocusedNode == -1 ||
        indexOfFocusedNode + 1 >= _focusNodes.length) {
      _focusNodes.first.requestFocus();
    } else {
      _focusNodes[indexOfFocusedNode + 1].requestFocus();
    }
  }

  @override
  void dispose() {
    _disposeControllersAndFocusNodes();
    super.dispose();
  }
}

/// Mutable state for a single seed word cell inside [SeedGrid].
class SeedGridElement {
  /// Creates a [SeedGridElement].
  SeedGridElement({
    required this.word,
    required this.isValid,
    required this.isShown,
  });

  /// Mnemonic word text in this cell.
  String word;

  /// Whether [word] is a valid BIP-39 mnemonic word.
  bool isValid;

  /// Whether the cell currently reveals [word] when obscured mode is enabled.
  bool isShown;
}
