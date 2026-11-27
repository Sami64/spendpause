import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return ios;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not configured for this platform.',
        );
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyDaDmK3XmHOrjmSbUuYs117Fg-C-vC57ls',
    appId: '1:906318528266:web:c1c6757fa392896c4a84f3',
    messagingSenderId: '906318528266',
    projectId: 'fb-ailogic26vrt-3233',
    authDomain: 'fb-ailogic26vrt-3233.firebaseapp.com',
    storageBucket: 'fb-ailogic26vrt-3233.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyBn-yBN5mSJRGAAdyt4DQMuQMTc4Kn_pI8',
    appId: '1:906318528266:android:268c24e67b0a093e4a84f3',
    messagingSenderId: '906318528266',
    projectId: 'fb-ailogic26vrt-3233',
    storageBucket: 'fb-ailogic26vrt-3233.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyAt7nq7-zb18woaLpQM_GiBKEijb0tWJfY',
    appId: '1:906318528266:ios:fa0d78369c6607764a84f3',
    messagingSenderId: '906318528266',
    projectId: 'fb-ailogic26vrt-3233',
    storageBucket: 'fb-ailogic26vrt-3233.firebasestorage.app',
    iosBundleId: 'com.spendpause.app',
  );

}