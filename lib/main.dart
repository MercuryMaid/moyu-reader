import 'package:material_ui/material_ui.dart';

import 'core/library.dart';
import 'platform/native.dart';
import 'ui/shelf_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  NativeBridge.initialise();
  final directory = await NativeBridge.booksDirectory();
  final library = Library(root: directory);
  await library.load();
  runApp(MoyuApp(library: library));
}

class MoyuApp extends StatelessWidget {
  const MoyuApp({super.key, required this.library});

  final Library library;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF6D5B4A);
    return MaterialApp(
      title: '墨读',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: seed,
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
      ),
      home: ShelfPage(library: library),
    );
  }
}
