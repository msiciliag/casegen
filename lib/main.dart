import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'language.dart';
import 'forum.dart';
export 'archive.dart' show Library;
export 'reader.dart' show Reader;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await restoreLanguage();
  } on Exception {
    /* Use Spanish if storage is unavailable. */
  }
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
    ),
  );
  runApp(const CaseGen());
}

class CaseGen extends StatelessWidget {
  const CaseGen({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: appLanguage,
    builder: (context, code, _) => MaterialApp(
      locale: Locale(code),
      supportedLocales: const [Locale("es"), Locale("en")],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      title: 'CaseGen',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xfff5f2ea),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xffff520d),
          primary: const Color(0xff191915),
          surface: const Color(0xfff5f2ea),
        ),
        dividerColor: const Color(0xffd5d0c3),
        visualDensity: VisualDensity.standard,
      ),
      home: const Forum(),
    ),
  );
}
