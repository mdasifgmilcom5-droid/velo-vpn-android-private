// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velo_vpn/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('VeloVPN home shows design + honest state', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const VeloApp());
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('No Logs'), findsOneWidget);
    expect(find.text('Singapore'), findsWidgets);
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.text('SESSION TIME'), findsOneWidget);
    await t.tap(find.text('Locations'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('United Kingdom'), findsOneWidget);
    await t.tap(find.text('Profile'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Server setup'), findsOneWidget);
  });
}
