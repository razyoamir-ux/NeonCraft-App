// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_craft_controller/main.dart';

void main() {
  test('server status uses the live backend version and player roster', () {
    final status = ServerStatus.fromControlJson({
      'is_online': true,
      'online_players': 2,
      'max_players': 100,
      'minecraft_version': '26.2',
      'server_name': '§1Nexuscraft',
      'motd': 'Welcome',
      'player_names': ['PlayerOne', 'PlayerTwo'],
      'updated_at': '2026-12-09T16:29:38Z',
    });

    expect(status.version, '26.2');
    expect(status.playersOnline, 2);
    expect(status.maxPlayers, 100);
    expect(status.players, ['PlayerOne', 'PlayerTwo']);
    expect(status.online, isTrue);
  });

  testWidgets('setup notice renders without backend configuration', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SetupNotice()));
    expect(find.text('NEXUS CRAFT'), findsOneWidget);
    expect(find.text('اتصال به سرویس احراز هویت تنظیم نشده است.'), findsOneWidget);
  });

  testWidgets('startup error screen stays visible after backend initialization fails', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: StartupErrorScreen(message: 'خطای آزمایشی'),
    ));
    expect(find.text('NEXUS CRAFT'), findsOneWidget);
    expect(find.text('برنامه اجرا شد، اما اتصال اولیه برقرار نشد.'), findsOneWidget);
    expect(find.text('خطای آزمایشی'), findsOneWidget);
  });
}
