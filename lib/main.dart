import 'package:flutter/material.dart';

void main() {
  runApp(const SairoApp());
}

class SairoApp extends StatelessWidget {
  const SairoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: '사이로',
      home: Scaffold(body: Center(child: Text('사이로'))),
    );
  }
}
