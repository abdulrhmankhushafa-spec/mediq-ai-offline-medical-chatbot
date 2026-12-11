import 'dart:async';
import 'package:flutter/material.dart';
import '../controllers/app_controller.dart';
import '../core/theme/app_theme.dart';
import '../screens/splash/splash_screen.dart';
import '../services/hybrid_rag_engine.dart';
import '../services/local_llm_service.dart';
import '../services/medical_rag_service.dart';

class MediqAiApp extends StatefulWidget {
  const MediqAiApp({super.key});

  @override
  State<MediqAiApp> createState() => _MediqAiAppState();
}

class _MediqAiAppState extends State<MediqAiApp> with WidgetsBindingObserver {
  Timer? _bgUnloadTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Lazy background warmup of pre-normalized vectors after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      HybridRagEngine.instance.warmupCache();
    });
  }

  @override
  void dispose() {
    _bgUnloadTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _bgUnloadTimer?.cancel();
      _bgUnloadTimer = null;
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _bgUnloadTimer?.cancel();
      _bgUnloadTimer = Timer(const Duration(minutes: 5), () {
        LocalLlmService.instance.unloadModel();
      });
    }
  }

  @override
  void didHaveMemoryPressure() {
    // Automatically release in-memory caches if Android warns of low RAM
    HybridRagEngine.instance.clearMemoryCache();
    MedicalRagService.clearAnswerCache();
    LocalLlmService.instance.handleMemoryPressure();
    super.didHaveMemoryPressure();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appController,
      builder: (context, _) {
        final isDark = appController.isDarkMode;
        final isArabic = appController.isArabic;
        return MaterialApp(
          title: 'MEDIQ AI',
          debugShowCheckedModeBanner: false,
          themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          builder: (context, child) => Directionality(
            textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(appController.fontScale),
              ),
              child: child!,
            ),
          ),
          home: const SplashScreen(),
        );
      },
    );
  }
}
