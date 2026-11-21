import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'core/app_controller.dart';
import 'core/licenses.dart';
import 'data/platform/orientation_lock.dart';
import 'data/repository/local_library_repository.dart';
import 'ui/screens/home_shell.dart';
import 'ui/screens/mode_select_screen.dart';
import 'ui/theme/kame_theme.dart';
Future<void> main()async {
  WidgetsFlutterBinding.ensureInitialized();
  registerKameLicenses();
  final dir=await getApplicationSupportDirectory();
  final controller=AppController(await LocalLibraryRepository.open(p.join(dir.path,'kame.sqlite')));
  await controller.initialize();
  await applyAppOrientation(controller.settings.orientationLock);
  runApp(KameApp(controller:controller));
}
class KameApp extends StatelessWidget {
  final AppController controller;
  const KameApp({super.key,required this.controller});
  @override Widget build(BuildContext context)=>ListenableBuilder(listenable:controller,builder:(context,_)=>MaterialApp(title:'Kame',debugShowCheckedModeBanner:false,theme:kameTheme(false),darkTheme:kameTheme(true),themeMode:controller.settings.theme=='dark'?ThemeMode.dark:ThemeMode.light,home:controller.mode==null?ModeSelectScreen(controller:controller):HomeShell(controller:controller)));
}
