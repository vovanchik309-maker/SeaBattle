import 'package:flutter/material.dart';

import 'ui/screens.dart';

void main() {
  runApp(const SeaBattleApp());
}

class SeaBattleApp extends StatelessWidget {
  const SeaBattleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Морской бой',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1976D2),
          brightness: Brightness.dark,
        ),
      ),
      home: const GameHost(),
    );
  }
}
