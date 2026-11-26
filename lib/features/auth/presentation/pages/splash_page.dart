/*
Tujuan: Opening mobile sambil bootstrap runtime dan verifikasi perangkat berjalan.
Caller: createRouter(), route /splash.
Dependensi: StanleyIntro, AuthBloc, SessionManager, DeviceSigningService.
Main Functions: SplashPage.
Side Effects: Init runtime, device-init, penyimpanan attestation dan navigasi.
*/
import 'dart:io' show Platform;

import 'package:android_id/android_id.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/security/device_signing_service.dart';
import '../../../../core/session/session_manager.dart';
import '../../../../core/utils/snackbar_helper.dart';
import '../bloc/auth_bloc.dart';
import '../bloc/auth_event.dart';
import '../bloc/auth_state.dart';
import '../widgets/stanley_intro.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key, this.initializeRuntime});

  final Future<void> Function()? initializeRuntime;

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  late final AuthBloc _authBloc;

  String _statusMessage = 'Menyiapkan aplikasi...';
  bool _hasError = false;
  bool _runtimeReady = false;
  bool _initializing = false;
  String? _destination;
  String? _errorTitle;
  String? _downloadUrl;
  String? _currentDeviceId;

  @override
  void initState() {
    super.initState();

    _authBloc = sl<AuthBloc>();

    WidgetsBinding.instance.addPostFrameCallback((_) => _startDeviceInit());
  }

  @override
  void dispose() {
    _authBloc.close();
    super.dispose();
  }

  // ── Device Attestation Flow ────────────────────────────
  Future<void> _startDeviceInit() async {
    if (!mounted || _initializing) return;
    _initializing = true;
    try {
      if (!_runtimeReady) {
        await widget.initializeRuntime?.call();
        _runtimeReady = true;
      }
      if (!mounted) return;
      if (sl<SessionManager>().isLoggedIn) {
        setState(() => _destination = '/home');
        return;
      }
      setState(() => _statusMessage = 'Verifikasi perangkat...');
      final deviceInfo = await _collectDeviceInfo();
      if (!mounted) return;
      _currentDeviceId = deviceInfo['deviceId'] as String?;
      _authBloc.add(DeviceInitRequested(deviceInfo: deviceInfo));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hasError = true;
        _errorTitle = 'Aplikasi Belum Siap';
        _statusMessage = 'Aplikasi belum dapat dimuat. Silakan coba lagi.';
      });
    } finally {
      _initializing = false;
    }
  }

  void _onAuthState(BuildContext context, AuthState state) async {
    if (!mounted) return;
    if (state is DeviceInitSuccess) {
      final result = state.result;
      if (result.isLatest) {
        final tempToken = (result.tempToken ?? '').trim();
        if (tempToken.isEmpty) {
          setState(() {
            _hasError = true;
            _errorTitle = 'Gagal Verifikasi';
            _statusMessage =
                'Token verifikasi perangkat tidak valid. Silakan coba lagi.';
            _downloadUrl = null;
          });
          return;
        }

        await sl<SessionManager>().setDeviceAttestation(
          tempToken: tempToken,
          deviceId: _currentDeviceId ?? '',
        );
        await DeviceSigningService().markRegistered();
        if (!mounted) return;
        setState(() {
          _statusMessage = 'Perangkat terverifikasi';
          _destination = '/login';
        });
      } else if (result.isForceUpdate) {
        setState(() {
          _hasError = true;
          _errorTitle = 'Update Diperlukan';
          _statusMessage = result.message ?? 'Aplikasi usang, wajib update.';
          _downloadUrl = result.downloadUrl;
        });
      }
    } else if (state is AuthError) {
      if (state.errorCode == 'FORCE_UPDATE') {
        setState(() {
          _hasError = true;
          _errorTitle = 'Update Diperlukan';
          _statusMessage = state.message;
          _downloadUrl = 'required';
        });
        AppNotification.showError(context, state.message);
        return;
      }

      if (state.errorCode == 'DEVICE_NOT_REGISTERED') {
        // Ensure next retry sends public key again for pinning flow.
        DeviceSigningService().resetRegistration();
      }
      setState(() {
        _hasError = true;
        _errorTitle = 'Gagal Verifikasi';
        _statusMessage = state.message;
      });
      AppNotification.showError(context, state.message);
    }
  }

  /// Collects device information.
  Future<Map<String, dynamic>> _collectDeviceInfo() async {
    final androidIdPlugin = AndroidId();
    final signingService = DeviceSigningService();
    final nowUtc = DateTime.now().toUtc();
    final timestamp = nowUtc.toIso8601String();
    final appVersion = '1.0.1';

    String? androidId;
    if (Platform.isAndroid) {
      try {
        androidId = await androidIdPlugin.getId();
      } catch (_) {
        androidId = null;
      }
    }

    final deviceId = await signingService.buildDeviceIdentity(
      androidId: androidId,
    );
    final signatureExtra = await signingService.buildDeviceInitExtra(
      deviceId: deviceId,
      appVersion: appVersion,
      timestamp: timestamp,
    );

    // Get actual location for sm_user_devices table
    Map<String, double> location = {'lat': -6.200000, 'lng': 106.816666};
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (serviceEnabled) {
        LocationPermission permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.whileInUse ||
            permission == LocationPermission.always) {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: LocationSettings(
              accuracy: LocationAccuracy.low,
              timeLimit: Duration(seconds: 3),
            ),
          );
          location = {'lat': pos.latitude, 'lng': pos.longitude};
        }
      }
    } catch (_) {}

    return {
      'deviceId': deviceId,
      'deviceModel': Platform.isAndroid ? 'Android Device' : 'iOS Device',
      'osVersion': Platform.operatingSystemVersion,
      'appVersion': appVersion,
      'timestamp': timestamp,
      'location': location,
      'eddsaSignature': signatureExtra['eddsaSignature'],
      if (signatureExtra['devicePublicKey'] != null)
        'devicePublicKey': signatureExtra['devicePublicKey'],
    };
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<AuthBloc, AuthState>(
      bloc: _authBloc,
      listener: _onAuthState,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: introBackground,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
        child: Scaffold(
          backgroundColor: introBackground,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        height: (constraints.maxHeight * .54).clamp(180, 420),
                        width: constraints.maxWidth,
                        child: StanleyIntro(
                          paused: _hasError,
                          finishing: _destination != null,
                          onFinished: () {
                            if (mounted && !_hasError && _destination != null) {
                              this.context.go(_destination!);
                            }
                          },
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                        child: _hasError
                            ? _buildErrorState()
                            : _buildLoadingState(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingState() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!MediaQuery.disableAnimationsOf(context))
          SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              valueColor: AlwaysStoppedAnimation<Color>(Color(0xfffaa95d)),
            ),
          ),
        SizedBox(height: 14),
        Text(
          _statusMessage,
          textAlign: TextAlign.center,
          semanticsLabel: _statusMessage,
          style: TextStyle(fontSize: 13, color: Color(0xffb4b3b8)),
        ),
      ],
    );
  }

  Widget _buildErrorState() {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _downloadUrl != null
                ? Icons.system_update_rounded
                : Icons.error_outline_rounded,
            size: 36,
            color: Color(0xfffaa95d),
          ),
          SizedBox(height: 12),
          Text(
            _errorTitle ?? 'Error',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: Color(0xffecebe8),
            ),
          ),
          SizedBox(height: 8),
          Text(
            _statusMessage,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Color(0xffb4b3b8)),
          ),
          SizedBox(height: 20),
          if (_downloadUrl != null)
            FilledButton.icon(
              onPressed: _openStore,
              icon: Icon(Icons.download_rounded, size: 18),
              label: Text('Update Sekarang'),
              style: FilledButton.styleFrom(
                backgroundColor: Color(0xfffaa95d),
                foregroundColor: introBackground,
                minimumSize: Size(44, 48),
                padding: EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              ),
            )
          else
            OutlinedButton(
              onPressed: () {
                setState(() {
                  _hasError = false;
                  _errorTitle = null;
                  _downloadUrl = null;
                  _destination = null;
                  _statusMessage = 'Menyiapkan aplikasi...';
                });
                _startDeviceInit();
              },
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: Color(0xfffaa95d)),
                foregroundColor: Color(0xfffaa95d),
                minimumSize: Size(44, 48),
              ),
              child: Text('Coba Lagi'),
            ),
        ],
      ),
    );
  }

  Future<void> _openStore() async {
    final fallbackUrl = Platform.isIOS
        ? AppConfig.iosStoreUrl
        : AppConfig.androidStoreUrl;
    final rawUrl = (_downloadUrl == null || _downloadUrl == 'required')
        ? fallbackUrl
        : _downloadUrl!;
    final launched = await launchUrl(
      Uri.parse(rawUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!launched && mounted) {
      AppNotification.showError(
        context,
        'Tidak dapat membuka halaman update aplikasi.',
      );
    }
  }
}
