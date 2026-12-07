import 'package:flutter/material.dart';
import '../services/notification_service.dart';
import '../services/balance_mensual_auto_service.dart';
import 'dashboard_screen.dart';
import 'agenda_screen.dart';
import 'cronograma_screen.dart';
import 'bodega_screen.dart';
import 'contabilidad_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 0;
  final Set<int> _pestanasMontadas = {0};
  late final List<Widget> _screens;

  @override
  void initState() {
    super.initState();
    _screens = [
      DashboardScreen(
        onVerTodasTareas: () {
          setState(() {
            _pestanasMontadas.add(2);
            _currentIndex = 2; // Va a la pestaña de Cronograma
          });
        },
      ),
      const AgendaScreen(),
      const CronogramaScreen(),
      const BodegaScreen(),
      const ContabilidadScreen(),
    ];

    // Tras el primer frame: pedir permisos, sincronizar recordatorios y generar balances mensuales cerrados
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await NotificationService.instance.solicitarPermisos();
      NotificationService.instance.iniciarSincronizacionRecordatorios();
      BalanceMensualAutoService.verificarYGenerarBalancesAutomaticos();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: IndexedStack(
        index: _currentIndex,
        children: List<Widget>.generate(
          _screens.length,
          (i) => _pestanasMontadas.contains(i) ? _screens[i] : const SizedBox.shrink(),
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.3),
              width: 1,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: Theme.of(context).brightness == Brightness.dark ? 0.3 : 0.08),
              blurRadius: 10,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          type: BottomNavigationBarType.fixed,
          backgroundColor: Colors.transparent,
          elevation: 0,
          selectedItemColor: Theme.of(context).colorScheme.primary,
          unselectedItemColor: Theme.of(context).colorScheme.onSurfaceVariant,
          selectedFontSize: 11,
          unselectedFontSize: 11,
          onTap: (index) {
            setState(() {
              _pestanasMontadas.add(index);
              _currentIndex = index;
            });
          },
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.dashboard_outlined),
              activeIcon: Icon(Icons.dashboard),
              label: 'Dashboard',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.calendar_today_outlined),
              activeIcon: Icon(Icons.calendar_today),
              label: 'Agenda',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.event_note_outlined),
              activeIcon: Icon(Icons.event_note),
              label: 'Cronograma',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.inventory_2_outlined),
              activeIcon: Icon(Icons.inventory_2),
              label: 'Bodega',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.account_balance_wallet_outlined),
              activeIcon: Icon(Icons.account_balance_wallet),
              label: 'Contable',
            ),
          ],
        ),
      ),
    );
  }
}