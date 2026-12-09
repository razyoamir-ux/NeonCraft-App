// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_craft_controller/main.dart';

void main() {
  testWidgets('setup notice renders without backend configuration', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SetupNotice()));
    expect(find.text('NEXUS CRAFT'), findsOneWidget);
    expect(find.text('اتصال به سرویس احراز هویت تنظیم نشده است.'), findsOneWidget);
  });
}

  testWidgets('startup error screen stays visible after backend initialization fails', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: StartupErrorScreen(message: 'خطای آزمایشی'),
    ));
    expect(find.text('NEXUS CRAFT'), findsOneWidget);
    expect(find.text('برنامه اجرا شد، اما اتصال اولیه برقرار نشد.'), findsOneWidget);
    expect(find.text('خطای آزمایشی'), findsOneWidget);
  });
}
