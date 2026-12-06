import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'screens/account_screen.dart';
import 'screens/book_screen.dart';
import 'screens/chat_screen.dart';
import 'screens/travel_screens.dart';
import 'screens/trips_screen.dart';

class CustomerApp extends StatelessWidget {
  const CustomerApp({super.key, required this.api, this.refreshEvery = const Duration(seconds: 15)});
  final ConciergeApi api;

  /// How often an open ride is read again (null in tests).
  final Duration? refreshEvery;

  @override
  Widget build(BuildContext context) => ApiScope(
        api: api,
        child: RefreshScope(
          every: refreshEvery,
          child: MaterialApp(
            title: 'CONCIERGE',
            debugShowCheckedModeBanner: false,
            theme: conciergeTheme(brightness: Brightness.light),
            darkTheme: conciergeTheme(),
            themeMode: ThemeMode.system,
            home: AuthGate(
              api: api,
              signIn: (_) => SignInScreen(api: api, subtitle: 'Chauffeurs, by appointment.'),
              signedIn: (_) => const HomeShell(),
            ),
          ),
        ),
      );
}

/// How often open screens read again (null: never, for tests).
class RefreshScope extends InheritedWidget {
  const RefreshScope({super.key, required this.every, required super.child});
  final Duration? every;
  static Duration? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RefreshScope>()?.every;
  @override
  bool updateShouldNotify(RefreshScope old) => old.every != every;
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  final _tripsKey = GlobalKey<TripsScreenState>();
  final _travelKey = GlobalKey<TravelScreenState>();
  final _chatKey = GlobalKey<ChatScreenState>();

  void _openTrips() {
    setState(() => _tab = 1);
    _tripsKey.currentState?.reload();
  }

  void _openStays(ListingKind? kind) {
    setState(() => _tab = 2);
    _travelKey.currentState?.showKind(kind);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: IndexedStack(index: _tab, children: [
          BookScreen(onBooked: _openTrips),
          TripsScreen(key: _tripsKey),
          TravelScreen(key: _travelKey),
          ChatScreen(key: _chatKey, onBooked: _openTrips, onOpenStays: _openStays),
          const AccountScreen(),
        ]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) {
            setState(() => _tab = i);
            if (i == 1) _tripsKey.currentState?.reload();
            if (i == 2) _travelKey.currentState?.reload();
            if (i == 3) _chatKey.currentState?.reload();
          },
          destinations: const [
            NavigationDestination(icon: Icon(Icons.directions_car_outlined), label: 'Book'),
            NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Trips'),
            NavigationDestination(icon: Icon(Icons.luggage_outlined), label: 'Travel'),
            NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Concierge'),
            NavigationDestination(icon: Icon(Icons.person_outline), label: 'Account'),
          ],
        ),
      );
}
