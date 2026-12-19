import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/vault_service.dart';

/// True only after a successful login in this page load. A reload resets it,
/// so every refresh lands back on the blank login page. Nothing is stored.
bool webSessionUnlocked = false;

/// Web-only entry point: a blank white page with two unlabeled, masked boxes.
/// Top box = 6-digit code, bottom box = rumus. Enter in either box submits.
class WebLoginScreen extends StatefulWidget {
  const WebLoginScreen({super.key});

  @override
  State<WebLoginScreen> createState() => _WebLoginScreenState();
}

class _WebLoginScreenState extends State<WebLoginScreen> {
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _rumusController = TextEditingController();
  final FocusNode _codeFocus = FocusNode();
  final FocusNode _rumusFocus = FocusNode();
  final VaultService _vaultService = VaultService();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    webSessionUnlocked = false;
  }

  @override
  void dispose() {
    _codeController.dispose();
    _rumusController.dispose();
    _codeFocus.dispose();
    _rumusFocus.dispose();
    super.dispose();
  }

  void _reset() {
    _codeController.clear();
    _rumusController.clear();
    _codeFocus.requestFocus();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final code = _codeController.text.trim();
    final rumus = _rumusController.text.trim().toLowerCase();
    if (!RegExp(r'^\d{6}$').hasMatch(code) || rumus.isEmpty) {
      _reset();
      return;
    }
    _busy = true;
    try {
      final vaultId = await _vaultService.loginToExistingVault(rumus, code);
      if (!mounted) return;
      webSessionUnlocked = true;
      context.go('/vault/$vaultId');
    } catch (_) {
      if (mounted) _reset();
    } finally {
      _busy = false;
    }
  }

  Widget _box(TextEditingController c, FocusNode f, {bool autofocus = false}) {
    const border = OutlineInputBorder(
      borderSide: BorderSide(color: Color(0xFFDDDDDD)),
      borderRadius: BorderRadius.all(Radius.circular(4)),
    );
    return TextField(
      controller: c,
      focusNode: f,
      autofocus: autofocus,
      obscureText: true,
      obscuringCharacter: '*',
      enableSuggestions: false,
      autocorrect: false,
      autofillHints: null,
      cursorColor: Colors.black54,
      style: const TextStyle(color: Colors.black87, fontSize: 16),
      decoration: const InputDecoration(
        filled: true,
        fillColor: Color(0xFFFBFAF8),
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: border,
        enabledBorder: border,
        focusedBorder: border,
      ),
      onSubmitted: (_) => _submit(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF2F1ED),
      body: Center(
        child: SizedBox(
          width: 240,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _box(_codeController, _codeFocus, autofocus: true),
              const SizedBox(height: 12),
              _box(_rumusController, _rumusFocus),
            ],
          ),
        ),
      ),
    );
  }
}
