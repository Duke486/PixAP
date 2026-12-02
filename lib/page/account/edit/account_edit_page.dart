import 'package:pixez/component/confirm_action.dart';
import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/component/settings_navigation.dart';
import 'package:pixez/component/apple_controls.dart';
/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/bridge/native_artwork_detail_bridge.dart';
import 'package:pixez/page/account/edit/account_edit_store.dart';

class AccountEditPage extends StatefulWidget {
  @override
  _AccountEditPageState createState() => _AccountEditPageState();
}

class _AccountEditPageState extends State<AccountEditPage> {
  late TextEditingController _passwordController,
      _oldPasswordController,
      _emailController,
      _accountController;
  AccountEditStore _accountEditStore = AccountEditStore();

  @override
  void initState() {
    _passwordController = TextEditingController();
    _emailController = TextEditingController();
    _accountController = TextEditingController();
    _oldPasswordController = TextEditingController();
    if (accountStore.now != null) {
      if (accountStore.now!.isMailAuthorized != 1) {
        _oldPasswordController.text = accountStore.now!.passWord;
      }
      _accountController.text = accountStore.now!.account;
      _emailController.text = accountStore.now!.mailAddress;
    }

    super.initState();
  }

  @override
  void dispose() {
    _passwordController.dispose();
    _oldPasswordController.dispose();
    _emailController.dispose();
    _accountController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_oldPasswordController.text.isEmpty || _emailController.text.isEmpty) {
      return;
    }
    if (_emailController.text.isNotEmpty &&
        !_emailController.text.contains('@')) {
      NativeFeedback.showText(text: I18n.of(context).invalid_email, kind: 'error');
      return;
    }
    bool success = await _accountEditStore.fetch(
      _emailController.text,
      null,
      _oldPasswordController.text,
      null,
    );
    if (success) {
      if (accountStore.now != null) {
        if (_emailController.text.isNotEmpty) {
          accountStore.now!.mailAddress = _emailController.text;
        }
        accountStore.updateSingle(accountStore.now!);
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${_accountEditStore.errorString}'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    }
  }

  Future<void> _showChangePasswordDialog() async {
    await showDialog(
      context: context,
      builder: (context) => _ChangePasswordDialog(
        oldPasswordController: _oldPasswordController,
        passwordController: _passwordController,
        email: _emailController.text,
        accountEditStore: _accountEditStore,
      ),
    );
  }

  Future<void> _showAccountDeletionDialog() async {
    confirmAction(context, title: I18n.of(context).account_deletion, action: I18n.of(context).ok, message: I18n.of(context).account_deletion_subtitle, destructive: true).then((ok) async {
      if (!ok || !mounted) return;
      await accountStore.deleteAll();
      if (!mounted) return;
      await NativeArtworkDetailBridge.openWebView(
        url: 'https://www.pixiv.net/leave_pixiv.php',
      );
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    final showTokenExport =
        accountStore.now != null && accountStore.now!.isMailAuthorized == 1;

    return Scaffold(
      appBar: AppBar(forceMaterialTransparency: inSettingsNavigation(context), leading: settingsBackButton(context),
        title: Text(I18n.of(context).account_message),
        actions: <Widget>[GlassActionButton(compact: true, label: I18n.of(context).save, onPressed: _save)],
      ),
      body: SingleChildScrollView(
        child: Column(
          children: [
            SettingsSection(
              margin: EdgeInsets.symmetric(horizontal: 8.0),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        TextFormField(
                          controller: _accountController,
                          enabled: false,
                          decoration: InputDecoration(
                            hintText: I18n.of(context).account,
                            labelText: I18n.of(context).account,
                          ),
                        ),
                        TextFormField(
                          controller: _emailController,
                          decoration: const InputDecoration(
                            hintText: 'Email',
                            labelText: 'Email',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (showTokenExport)
              SettingsSection(
                margin: const EdgeInsets.fromLTRB(8, 16, 8, 0),
                child: ListTile(
                  leading: Icon(Apple.CupertinoIcons.lock_shield),
                  title: Text(I18n.of(context).export + " Token"),
                  trailing: Icon(Apple.CupertinoIcons.doc_on_doc),
                  onTap: () async {
                    Clipboard.setData(
                      ClipboardData(text: accountStore.now!.refreshToken),
                    );
                    NativeFeedback.showText(
                      text: I18n.of(context).copied_to_clipboard,
                    );
                  },
                ),
              ),
            SettingsSection(
              margin: const EdgeInsets.fromLTRB(8, 16, 8, 0),
              child: ListTile(
                leading: Icon(Apple.CupertinoIcons.lock),
                title: Text(I18n.of(context).change_password),
                trailing: Icon(Apple.CupertinoIcons.chevron_right),
                onTap: _showChangePasswordDialog,
              ),
            ),
            const SizedBox(height: 24),
            SettingsSection(
              margin: EdgeInsets.symmetric(horizontal: 8.0),
              child: ListTile(
                leading: Icon(Apple.CupertinoIcons.trash, color: errorColor),
                title: Text(
                  I18n.of(context).account_deletion,
                  style: TextStyle(color: errorColor),
                ),
                onTap: _showAccountDeletionDialog,
              ),
            ),
            Container(height: MediaQuery.of(context).padding.bottom + 20),
          ],
        ),
      ),
    );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  final TextEditingController oldPasswordController;
  final TextEditingController passwordController;
  final String email;
  final AccountEditStore accountEditStore;

  const _ChangePasswordDialog({
    required this.oldPasswordController,
    required this.passwordController,
    required this.email,
    required this.accountEditStore,
  });

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  bool _obscureText = true;
  String _errorMessage = "";

  void _toggle() {
    setState(() {
      _obscureText = !_obscureText;
    });
  }

  Future<void> _submit() async {
    if (widget.oldPasswordController.text.isEmpty ||
        widget.passwordController.text.isEmpty) {
      return;
    }
    setState(() {
      _errorMessage = "";
    });
    final success = await widget.accountEditStore.fetch(
      widget.email,
      widget.passwordController.text,
      widget.oldPasswordController.text,
      null,
    );
    if (!mounted) return;
    if (success) {
      if (accountStore.now != null) {
        accountStore.now!.passWord = widget.passwordController.text;
        accountStore.updateSingle(accountStore.now!);
      }
      widget.oldPasswordController.text = widget.passwordController.text;
      widget.passwordController.clear();
      Navigator.of(context).pop();
    } else {
      setState(() {
        _errorMessage = widget.accountEditStore.errorString ?? "";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              I18n.of(context).change_password,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            TextFormField(
              autofocus: true,
              obscureText: _obscureText,
              controller: widget.oldPasswordController,
              decoration: InputDecoration(
                hintText: I18n.of(context).current_password,
                labelText: I18n.of(context).current_password,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureText ? Apple.CupertinoIcons.eye : Apple.CupertinoIcons.eye_slash,
                  ),
                  onPressed: _toggle,
                ),
              ),
            ),
            TextFormField(
              obscureText: _obscureText,
              controller: widget.passwordController,
              decoration: InputDecoration(
                hintText: I18n.of(context).new_password,
                labelText: I18n.of(context).new_password,
              ),
              onFieldSubmitted: (_) => _submit(),
            ),
            if (_errorMessage.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.2,
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      _errorMessage,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(I18n.of(context).cancel),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _submit, child: Text(I18n.of(context).ok)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
