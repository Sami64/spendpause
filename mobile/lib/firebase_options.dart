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
    apiKey: 'AIzaSyD3zzSg0laI3ju_J8mB-cFpCW9GEEvXUNk',
    appId: '1:2192585264:web:fc3f3db65208f991b5f3f5',
    messagingSenderId: '2192585264',
    projectId: 'spendpause-gh',
    authDomain: 'spendpause-gh.firebaseapp.com',
    storageBucket: 'spendpause-gh.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCHf24Orh4PHgFRknye6NEbww8JmX2FR4c',
    appId: '1:2192585264:android:8856ad09cc888343b5f3f5',
    messagingSenderId: '2192585264',
    projectId: 'spendpause-gh',
    storageBucket: 'spendpause-gh.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyADUl9kLXJ-Y9lQ6fAwAYZcXxZbsi-35xk',
    appId: '1:2192585264:ios:3e2e62962da54825b5f3f5',
    messagingSenderId: '2192585264',
    projectId: 'spendpause-gh',
    storageBucket: 'spendpause-gh.firebasestorage.app',
    iosBundleId: 'com.spendpause.app',
  );
}
