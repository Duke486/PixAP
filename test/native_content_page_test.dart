import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/bridge/native_content_page.dart';

void main() {
  testWidgets('native toolbar dispatches actions only to its visible route',
      (tester) async {
    const chrome = MethodChannel('pixez/contentChrome');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(chrome, (call) async => calls.add(call));
    addTearDown(() => messenger.setMockMethodCallHandler(chrome, null));
    var taps = 0;
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: const SizedBox()));
    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => NativeContentPage(
      route: 'novel', title: 'Reader',
      actions: [NativeToolbarAction('bookmark', 'Bookmark', () => taps++,
        alternateLabel: 'Private', alternate: () => taps += 10)],
      child: const Text('content'),
    )));
    await tester.pumpAndSettle();
    final spec = calls.last.arguments as Map;
    expect(spec['route'], 'novel');
    expect((spec['actions'] as List).first['alternate'], 'Private');
    final events = 'pixez/contentChrome/${spec['id']}';
    Future<void> send(String method) async {
      await messenger.handlePlatformMessage(events,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, 0)), (_) {});
      await tester.pumpAndSettle();
    }
    await send('action');
    await send('alternate');
    expect(taps, 11);
    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('next')));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'clear');
    await send('action');
    expect(taps, 11);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(calls.last.method, 'set');
    await send('back');
    expect(find.text('content'), findsNothing);
    expect(calls.last.method, 'clear');
  });
}
