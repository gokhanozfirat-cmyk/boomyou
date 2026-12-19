import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/supabase_client.dart';
import '../core/theme.dart';
import '../services/vault_service.dart';

/// Web-only entry point: rumus + code login straight into the vault.
/// No game, no idle lock. The last opened vault is remembered in this browser
/// so a reload goes straight back to the conversation list.
class WebLoginScreen extends StatefulWidget {
  final bool autoResume;
  const WebLoginScreen({super.key, this.autoResume = false});

  static const String lastVaultKey = 'web_last_vault_id';

  @override
  State<WebLoginScreen> createState() => _WebLoginScreenState();
}

class _WebLoginScreenState extends State<WebLoginScreen> {
  final TextEditingController _rumusController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  final VaultService _vaultService = VaultService();
  bool _isLoading = false;
  bool _checkingSaved = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _resumeOrClear();
  }

  @override
  void dispose() {
    _rumusController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _resumeOrClear() async {
    final prefs = await SharedPreferences.getInstance();
    if (!widget.autoResume) {
      // Reached via the lock button: forget the remembered vault.
      await prefs.remove(WebLoginScreen.lastVaultKey);
      if (mounted) setState(() => _checkingSaved = false);
      return;
    }
    final saved = prefs.getString(WebLoginScreen.lastVaultKey);
    if (saved != null && saved.isNotEmpty) {
      try {
        final ok = await supabase
            .rpc('caller_can_access_vault', params: {'p_vault': saved});
        if (ok == true && mounted) {
          context.go('/vault/$saved');
          return;
        }
      } catch (_) {}
      await prefs.remove(WebLoginScreen.lastVaultKey);
    }
    if (mounted) setState(() => _checkingSaved = false);
  }

  Future<void> _onLogin() async {
    final rumus = _rumusController.text.trim().toLowerCase();
    final code = _codeController.text.trim();
    if (rumus.isEmpty || code.length != 6) {
      setState(() => _errorMessage = 'Rumus ve 6 haneli şifreyi gir.');
      return;
    }
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final vaultId = await _vaultService.loginToExistingVault(rumus, code);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(WebLoginScreen.lastVaultKey, vaultId);
      if (!mounted) return;
      context.go('/vault/$vaultId');
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Rumus veya şifre yanlış.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBackground,
      body: Center(
        child: _checkingSaved
            ? const CircularProgressIndicator(color: kAccentGreen)
            : ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Oturum Aç',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.orbitron(
                          color: kTextPrimary,
                          fontSize: 22,
                        ),
                      ),
                      const SizedBox(height: 24),
                      TextField(
                        controller: _rumusController,
                        autofocus: true,
                        style: GoogleFonts.orbitron(color: kTextPrimary),
                        decoration: const InputDecoration(hintText: 'Rumus'),
                        textInputAction: TextInputAction.next,
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _codeController,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        style: GoogleFonts.orbitron(
                          color: kTextPrimary,
                          letterSpacing: 8,
                        ),
                        decoration:
                            const InputDecoration(hintText: 'Şifre (6 hane)'),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _isLoading ? null : _onLogin(),
                      ),
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      ],
                      const SizedBox(height: 20),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: kAccentGreen,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: _isLoading ? null : _onLogin,
                        child: _isLoading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: kTextPrimary,
                                ),
                              )
                            : Text(
                                'Giriş',
                                style:
                                    GoogleFonts.orbitron(color: kTextPrimary),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
