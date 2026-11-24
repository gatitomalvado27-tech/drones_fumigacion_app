import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/servicio_model.dart';
import '../services/pdf_service.dart';
import '../theme/agro_theme.dart';

class EstadoCuentaClienteSheet extends StatefulWidget {
  final String clienteNombre;
  final String clienteCedula;
  final String clienteTelefono;
  final String fincaUbicacion;
  final List<ServicioModel> todosServiciosCliente;
  final double? saldoAFavorCliente;
  final VoidCallback? onEnviarWhatsApp;

  const EstadoCuentaClienteSheet({
    super.key,
    required this.clienteNombre,
    this.clienteCedula = '',
    required this.clienteTelefono,
    required this.fincaUbicacion,
    required this.todosServiciosCliente,
    this.saldoAFavorCliente,
    this.onEnviarWhatsApp,
  });

  static Future<void> mostrar(
    BuildContext context, {
    required String clienteNombre,
    String clienteCedula = '',
    required String clienteTelefono,
    required String fincaUbicacion,
    required List<ServicioModel> todosServiciosCliente,
    double? saldoAFavorCliente,
    VoidCallback? onEnviarWhatsApp,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => EstadoCuentaClienteSheet(
        clienteNombre: clienteNombre,
        clienteCedula: clienteCedula,
        clienteTelefono: clienteTelefono,
        fincaUbicacion: fincaUbicacion,
        todosServiciosCliente: todosServiciosCliente,
        saldoAFavorCliente: saldoAFavorCliente,
        onEnviarWhatsApp: onEnviarWhatsApp,
      ),
    );
  }

  /// Filtrado puro reutilizable y verificable en pruebas unitarias.
  static List<ServicioModel> filtrarServiciosPorRango(
    List<ServicioModel> servicios,
    DateTimeRange? rango, {
    String filtroEstado = 'TODAS', // 'TODAS', 'COMPLETADAS', 'PROGRAMADAS'
  }) {
    var activos = servicios.where((s) => s.estado != 'CANCELADO').toList();

    if (rango != null) {
      final ini = DateTime(rango.start.year, rango.start.month, rango.start.day);
      final fin = DateTime(rango.end.year, rango.end.month, rango.end.day, 23, 59, 59);
      activos = activos
          .where((s) => !s.fecha.isBefore(ini) && !s.fecha.isAfter(fin))
          .toList();
    }

    if (filtroEstado == 'COMPLETADAS') {
      activos = activos.where((s) => s.estado == 'COMPLETADO').toList();
    } else if (filtroEstado == 'PROGRAMADAS') {
      activos = activos.where((s) => s.estado != 'COMPLETADO').toList();
    }

    activos.sort((a, b) => a.fecha.compareTo(b.fecha));
    return activos;
  }

  @override
  State<EstadoCuentaClienteSheet> createState() => _EstadoCuentaClienteSheetState();
}

class _EstadoCuentaClienteSheetState extends State<EstadoCuentaClienteSheet> {
  String _preset = 'TODO'; // 'TODO', '15_DIAS', 'ESTE_MES', '30_DIAS', 'PERSONALIZADO'
  String _filtroEstado = 'TODAS'; // 'TODAS', 'COMPLETADAS', 'PROGRAMADAS'
  late DateTime _fechaDesde;
  late DateTime _fechaHasta;
  bool _usarRangoFechas = false;

  final NumberFormat _currencyFormat = NumberFormat.currency(
    locale: 'es_CO',
    symbol: '\$',
    decimalDigits: 0,
  );

  @override
  void initState() {
    super.initState();
    final activos = widget.todosServiciosCliente
        .where((s) => s.estado != 'CANCELADO')
        .toList()
      ..sort((a, b) => a.fecha.compareTo(b.fecha));

    if (activos.isNotEmpty) {
      final prim = activos.first.fecha;
      final ult = activos.last.fecha;
      _fechaDesde = DateTime(prim.year, prim.month, prim.day);
      _fechaHasta = DateTime(ult.year, ult.month, ult.day);
    } else {
      final hoy = DateTime.now();
      _fechaDesde = DateTime(hoy.year, hoy.month, 1);
      _fechaHasta = DateTime(hoy.year, hoy.month, hoy.day);
    }
  }

  DateTimeRange? get _rangoActivo =>
      _usarRangoFechas ? DateTimeRange(start: _fechaDesde, end: _fechaHasta) : null;

  void _aplicarPreset(String preset) {
    final ahora = DateTime.now();
    final hoy = DateTime(ahora.year, ahora.month, ahora.day);

    if (preset == 'TODO') {
      final activos = widget.todosServiciosCliente
          .where((s) => s.estado != 'CANCELADO')
          .toList()
        ..sort((a, b) => a.fecha.compareTo(b.fecha));
      setState(() {
        _preset = 'TODO';
        _usarRangoFechas = false;
        if (activos.isNotEmpty) {
          _fechaDesde = DateTime(activos.first.fecha.year, activos.first.fecha.month, activos.first.fecha.day);
          _fechaHasta = DateTime(activos.last.fecha.year, activos.last.fecha.month, activos.last.fecha.day);
        }
      });
    } else if (preset == '15_DIAS') {
      setState(() {
        _preset = preset;
        _usarRangoFechas = true;
        _fechaDesde = hoy.subtract(const Duration(days: 15));
        _fechaHasta = hoy;
      });
    } else if (preset == 'ESTE_MES') {
      setState(() {
        _preset = preset;
        _usarRangoFechas = true;
        _fechaDesde = DateTime(hoy.year, hoy.month, 1);
        _fechaHasta = DateTime(hoy.year, hoy.month + 1, 0);
      });
    } else if (preset == '30_DIAS') {
      setState(() {
        _preset = preset;
        _usarRangoFechas = true;
        _fechaDesde = hoy.subtract(const Duration(days: 30));
        _fechaHasta = hoy;
      });
    }
  }

  Future<void> _seleccionarFechaDesde() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _fechaDesde,
      firstDate: DateTime(2022),
      lastDate: DateTime(2030),
      helpText: 'Fecha inicial del intervalo',
    );
    if (d != null && mounted) {
      setState(() {
        _preset = 'PERSONALIZADO';
        _usarRangoFechas = true;
        _fechaDesde = DateTime(d.year, d.month, d.day);
        if (_fechaHasta.isBefore(_fechaDesde)) {
          _fechaHasta = _fechaDesde;
        }
      });
    }
  }

  Future<void> _seleccionarFechaHasta() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _fechaHasta.isBefore(_fechaDesde) ? _fechaDesde : _fechaHasta,
      firstDate: DateTime(2022),
      lastDate: DateTime(2030),
      helpText: 'Fecha final del intervalo',
    );
    if (d != null && mounted) {
      setState(() {
        _preset = 'PERSONALIZADO';
        _usarRangoFechas = true;
        _fechaHasta = DateTime(d.year, d.month, d.day);
        if (_fechaDesde.isAfter(_fechaHasta)) {
          _fechaDesde = _fechaHasta;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = AgroTheme.getPrimary(context);
    final text = AgroTheme.getText(context);
    final subtext = AgroTheme.getSubtext(context);
    final border = AgroTheme.getBorder(context);

    // Todos en el rango de fechas (para mostrar contadores de completadas vs incompletas)
    final todosEnRango = EstadoCuentaClienteSheet.filtrarServiciosPorRango(
      widget.todosServiciosCliente,
      _rangoActivo,
    );
    final countCompEnRango = todosEnRango.where((s) => s.estado == 'COMPLETADO').length;
    final countProgEnRango = todosEnRango.length - countCompEnRango;

    // Lista final aplicando también el filtro de estado elegido
    final filtrados = EstadoCuentaClienteSheet.filtrarServiciosPorRango(
      widget.todosServiciosCliente,
      _rangoActivo,
      filtroEstado: _filtroEstado,
    );

    final double totalFacturado = filtrados.fold(0.0, (a, b) => a + b.precioTotal);
    final double totalAbonado = filtrados.fold(0.0, (a, b) => a + b.totalAbonado);
    final double totalSaldo = filtrados.fold(0.0, (a, b) => a + b.saldoPendiente);
    final double totalHa = filtrados.fold(0.0, (a, b) => a + b.hectareas);

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      minChildSize: 0.55,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(Icons.account_balance_wallet_outlined, color: primary, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Estado de Cuenta • ${widget.clienteNombre}',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: text),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Selecciona el intervalo de fechas para generar el PDF',
                          style: TextStyle(fontSize: 11.5, color: subtext),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // SELECTOR DIRECTO DE INTERVALO: DESDE — HASTA
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        side: BorderSide(
                          color: _usarRangoFechas ? primary : border.withValues(alpha: 0.6),
                        ),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: Icon(Icons.calendar_today, size: 15, color: primary),
                      label: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Desde', style: TextStyle(fontSize: 10, color: subtext)),
                          Text(
                            DateFormat('dd/MM/yyyy').format(_fechaDesde),
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: text),
                          ),
                        ],
                      ),
                      onPressed: _seleccionarFechaDesde,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        side: BorderSide(
                          color: _usarRangoFechas ? primary : border.withValues(alpha: 0.6),
                        ),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: Icon(Icons.event_available, size: 15, color: primary),
                      label: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Hasta', style: TextStyle(fontSize: 10, color: subtext)),
                          Text(
                            DateFormat('dd/MM/yyyy').format(_fechaHasta),
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: text),
                          ),
                        ],
                      ),
                      onPressed: _seleccionarFechaHasta,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 8),

              // ATAJOS RÁPIDOS DE INTERVALO
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildPresetChip('TODO', 'Todas las fechas'),
                    const SizedBox(width: 6),
                    _buildPresetChip('15_DIAS', 'Últimos 15d'),
                    const SizedBox(width: 6),
                    _buildPresetChip('ESTE_MES', 'Este mes'),
                    const SizedBox(width: 6),
                    _buildPresetChip('30_DIAS', 'Últimos 30d'),
                  ],
                ),
              ),

              const SizedBox(height: 8),

              // FILTRO DE ESTADO DENTRO DEL INTERVALO (TODAS / COMPLETADAS / INCOMPLETAS)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      selected: _filtroEstado == 'TODAS',
                      label: Text('Todas (${todosEnRango.length})', style: const TextStyle(fontSize: 11.5)),
                      onSelected: (_) => setState(() => _filtroEstado = 'TODAS'),
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      selected: _filtroEstado == 'COMPLETADAS',
                      label: Text('Completadas ($countCompEnRango)', style: const TextStyle(fontSize: 11.5)),
                      onSelected: (_) => setState(() => _filtroEstado = 'COMPLETADAS'),
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      selected: _filtroEstado == 'PROGRAMADAS',
                      label: Text('Incompletas / Prog. ($countProgEnRango)', style: const TextStyle(fontSize: 11.5)),
                      onSelected: (_) => setState(() => _filtroEstado = 'PROGRAMADAS'),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // RESUMEN DE TOTALES DEL INTERVALO
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border.withValues(alpha: 0.45)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${filtrados.length} programaci${filtrados.length == 1 ? 'ón' : 'ones'} • ${totalHa.toStringAsFixed(1)} Ha',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: primary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Facturado: ${_currencyFormat.format(totalFacturado)}  •  Abonado: ${_currencyFormat.format(totalAbonado)}',
                          style: TextStyle(fontSize: 11, color: subtext),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('Saldo', style: TextStyle(fontSize: 10, color: subtext)),
                        Text(
                          _currencyFormat.format(totalSaldo),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: totalSaldo > 0 ? Colors.orangeAccent : const Color(0xFF22C55E),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // LISTA PREVIA DE PROGRAMACIONES DEL RANGO
              Expanded(
                child: filtrados.isEmpty
                    ? Center(
                        child: Text(
                          'No hay programaciones en el intervalo seleccionado.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: subtext),
                        ),
                      )
                    : ListView.separated(
                        controller: scrollController,
                        itemCount: filtrados.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final s = filtrados[idx];
                          final esComp = s.estado == 'COMPLETADO';
                          final colorOp = esComp
                              ? const Color(0xFF22C55E)
                              : (s.estado == 'EN_PROCESO' ? Colors.lightBlueAccent : Colors.orangeAccent);
                          final labelOp = esComp
                              ? 'COMPLETADO'
                              : (s.estado == 'EN_PROCESO' ? 'EN PROCESO' : 'PROGRAMADO');

                          return Container(
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: Theme.of(context).scaffoldBackgroundColor,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: border.withValues(alpha: 0.45)),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: colorOp,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${DateFormat('dd/MM/yyyy').format(s.fecha)} • ${s.cultivo} (${s.hectareas.toStringAsFixed(1)} Ha)',
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: text),
                                      ),
                                      const SizedBox(height: 3),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: colorOp.withValues(alpha: 0.15),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              labelOp,
                                              style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: colorOp),
                                            ),
                                          ),
                                          Text(
                                            s.pagado
                                                ? 'PAGADO'
                                                : (s.totalAbonado > 0 ? 'CON ABONO' : 'PENDIENTE'),
                                            style: TextStyle(fontSize: 10.5, color: subtext),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      _currencyFormat.format(s.precioTotal),
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: text),
                                    ),
                                    if (s.saldoPendiente > 0)
                                      Text(
                                        'Debe: ${_currencyFormat.format(s.saldoPendiente)}',
                                        style: const TextStyle(fontSize: 10.5, color: Colors.orangeAccent),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),

              const SizedBox(height: 12),

              // BOTONES FINALES
              Row(
                children: [
                  if (widget.onEnviarWhatsApp != null) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF25D366),
                          side: const BorderSide(color: Color(0xFF25D366)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: const Icon(Icons.chat, size: 17),
                        label: const Text('WhatsApp', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                        onPressed: () {
                          Navigator.pop(context);
                          widget.onEnviarWhatsApp?.call();
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: const Text('Generar PDF del Intervalo', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                      onPressed: filtrados.isEmpty
                          ? null
                          : () {
                              Navigator.pop(context);
                              final rangoParaPdf = DateTimeRange(
                                start: _fechaDesde,
                                end: _fechaHasta,
                              );
                              PdfService.generarYCompartirEstadoCuentaCliente(
                                clienteNombre: widget.clienteNombre,
                                clienteCedula: widget.clienteCedula,
                                clienteTelefono: widget.clienteTelefono,
                                fincaUbicacion: widget.fincaUbicacion,
                                serviciosCliente: filtrados,
                                saldoAFavorCliente: widget.saldoAFavorCliente,
                                rangoFechas: rangoParaPdf,
                              );
                            },
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPresetChip(String id, String label) {
    final sel = _preset == id;
    return ChoiceChip(
      selected: sel,
      label: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: sel ? FontWeight.bold : FontWeight.w500)),
      onSelected: (_) => _aplicarPreset(id),
    );
  }
}
