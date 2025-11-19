import 'package:convocation_qr/screens/scanner_screen.dart';
import 'package:flutter/material.dart';

void main() {
  runApp(const QRScannerApp());
}

class QRScannerApp extends StatelessWidget {
  const QRScannerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'QR Scanner',
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      home: const ScannerScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}
