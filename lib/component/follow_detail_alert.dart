import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/component/glass_sheet.dart';
import 'package:pixez/component/apple_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/network/api_client.dart';

class FollowDetailAlert extends StatefulHookConsumerWidget {
  final int id;
  final Function(bool follow, String restrict) onConfirm;
  const FollowDetailAlert({
    super.key,
    required this.id,
    required this.onConfirm,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _State();
}

class _State extends ConsumerState<FollowDetailAlert> {
  late final id = widget.id;
  bool _isFollowed = false;
  String _restrict = 'private';
  bool _isLoading = false;
  bool _failed = false;
  @override
  void initState() {
    super.initState();
    _init();
  }

  _init() async {
    try {
      setState(() {
        _isLoading = true; _failed = false;
      });
      final followDetail = await apiClient.getUserFollowDetail(id);
      if (mounted) {
        setState(() {
          _isFollowed = followDetail.isFollowed;
          _restrict = followDetail.restrict.isNotEmpty
              ? followDetail.restrict
              : 'private';
          _isLoading = false;
        });
      }
    } catch (e) {
      print(e);
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        setState(() => _failed = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: GestureDetector(
        onTap: () {
          Navigator.of(context).pop();
        },
        behavior: HitTestBehavior.opaque,
        child: Container(
          child: Center(
            child: GestureDetector(
              onTap: () {},
              child: Container(
                margin: const EdgeInsets.all(16),
                constraints: BoxConstraints(maxWidth: 300),
                child: Builder(builder: (context) {
                  final content = _isLoading
                    ? Container(
                        height: 100,
                        child: const Center(child: Apple.CupertinoActivityIndicator()))
                    : _failed ? TextButton(onPressed: _init, child: Text(I18n.of(context).loading_failed_retry_message)) : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          glassSwitchTile(SwitchListTile(
                            value: _restrict == 'private',
                            title: Text(I18n.of(context).quietly_follow),
                            onChanged: (value) {
                              setState(() {
                                _restrict = value ? 'private' : 'public';
                              });
                            },
                          )),
                          Divider(
                            height: 1,
                          ),
                          if (_isFollowed)
                            Container(
                              child: TextButton(
                                onPressed: () {
                                  widget.onConfirm(false, _restrict);
                                  Navigator.of(context).pop();
                                },
                                child: Text(I18n.of(context).cancel_follow),
                              ),
                            ),
                          Row(
                            children: [
                              Expanded(
                                child: TextButton(
                                  onPressed: () {
                                    Navigator.of(context).pop();
                                  },
                                  child: Text(I18n.of(context).cancel),
                                ),
                              ),
                              Expanded(child: _rightButton())
                            ],
                          )
                        ],
                      );
                  return usesNativeFormControls ? GlassPanel(child: content)
                      : Material(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(16), child: content);
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _rightButton() {
    if (_isFollowed)
      return TextButton(
        onPressed: () {
          widget.onConfirm(true, _restrict);
          Navigator.of(context).pop();
        },
        child: Text(I18n.of(context).save),
      );
    else
      return TextButton(
        onPressed: () {
          widget.onConfirm(true, _restrict);
          Navigator.of(context).pop();
        },
        child: Text(I18n.of(context).start_follow),
      );
  }
}
