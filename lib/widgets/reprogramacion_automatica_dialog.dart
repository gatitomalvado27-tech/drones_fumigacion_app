import 'dart:math';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import '../models/dia_no_laborable_model.dart';
import '../models/servicio_model.dart';
import '../services/agenda_validacion_service.dart';
import '../services/contabilidad_auto_service.dart';
import '../services/notification_service.dart';
import '../theme/agro_theme.dart';
import '../utils/time_picker_helper.dart';

class ReprogramacionAutomaticaDialog extends StatefulWidget {
  final ServicioModel servicioCompletado;

  const ReprogramacionAutomaticaDialog({
    super.key,
    required this.servicioCompletado,
  });

  static Future<bool?> mostrar(BuildContext context, ServicioModel servicio) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => ReprogramacionAutomaticaDialog(servicioCompletado: servicio),
    );
  }

  /// Calcula una fecha aleatoria disponible dentro del mes en curso (o el mes
  /// siguiente si ya quedan menos de 3 días del mes actual), evitando días no laborables.
  static DateTime calcularFechaAleatoriaEnMes({
    required DateTime fechaBase,
    Set<String> diasBloqueadosIds = const {},
    Random? random,
  }) {
    final rng = random ?? Random();
    final hoy = DateTime(fechaBase.year, fechaBase.month, fechaBase.day);
    final ultimoDiaMesActual = DateTime(hoy.year, hoy.month + 1, 0);

    final candidatos = <DateTime>[];
    // Si quedan al menos 2 días en el mes actual, buscar entre mañana y fin de mes
    if (ultimoDiaMesActual.day - hoy.day >= 2) {
      for (int d = hoy.day + 1; d <= ultimoDiaMesActual.day; d++) {
        final f = DateTime(hoy.year, hoy.month, d, fechaBase.hour, fechaBase.minute);
        if (!diasBloqueadosIds.contains(DiaNoLaborableModel.generarIdFecha(f))) {
          candidatos.add(f);
        }
      }
    }

    // Si no hubo disponibles en lo que resta del mes actual, usar el próximo mes
    if (candidatos.isEmpty) {
      final inicioProximo = DateTime(hoy.year, hoy.month + 1, 1);
      final ultimoProximo = DateTime(hoy.year, hoy.month + 2, 0);
      for (int d = 1; d <= ultimoProximo.day; d++) {
        final f = DateTime(inicioProximo.year, inicioProximo.month, d, fechaBase.hour, fechaBase.minute);
        if (!diasBloqueadosIds.contains(DiaNoLaborableModel.generarIdFecha(f))) {
          candidatos.add(f);
        }
      }
    }

    if (candidatos.isEmpty) {
      return fechaBase.add(const Duration(days: 15));
    }
    return candidatos[rng.nextInt(candidatos.length)];
  }

  @override
  State<ReprogramacionAutomaticaDialog> createState() =>
      _ReprogramacionAutomaticaDialogState();
}

class _ReprogramacionAutomaticaDialogState
    extends State<ReprogramacionAutomaticaDialog> {
  String _opcion = '7_DIAS'; // '7_DIAS', '15_DIAS', 'ALEATORIO', 'CRONOGRAMA'
  late DateTime _fechaElegida;
  late TimeOfDay _horaElegida;
  Set<String> _diasNoLaborables = {};
  bool _guardando = false;

  @override
  void initState() {
    super.initState();
    final ahora = DateTime.now();
    final baseHora = widget.servicioCompletado.fecha;
    _horaElegida = TimeOfDay(hour: baseHora.hour, minute: baseHora.minute);
    _fechaElegida = DateTime(ahora.year, ahora.month, ahora.day)
        .add(const Duration(days: 7));
    _cargarDiasNoLaborables();
  }

  Future<void> _cargarDiasNoLaborables() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('dias_no_laborables')
          .get();
      if (mounted) {
        setState(() {
          _diasNoLaborables = snap.docs.map((d) => d.id).toSet();
        });
      }
    } catch (_) {}
  }

  DateTime get _fechaHoraFinal => DateTime(
        _fechaElegida.year,
        _fechaElegida.month,
        _fechaElegida.day,
        _horaElegida.hour,
        _horaElegida.minute,
      );

  void _seleccionarOpcion(String op) async {
    final ahora = DateTime.now();
    final baseHoy = DateTime(ahora.year, ahora.month, ahora.day, _horaElegida.hour, _horaElegida.minute);

    if (op == '7_DIAS') {
      setState(() {
        _opcion = op;
        _fechaElegida = baseHoy.add(const Duration(days: 7));
      });
    } else if (op == '15_DIAS') {
      setState(() {
        _opcion = op;
        _fechaElegida = baseHoy.add(const Duration(days: 15));
      });
    } else if (op == 'ALEATORIO') {
      final aleatoria = ReprogramacionAutomaticaDialog.calcularFechaAleatoriaEnMes(
        fechaBase: baseHoy,
        diasBloqueadosIds: _diasNoLaborables,
      );
      setState(() {
        _opcion = op;
        _fechaElegida = aleatoria;
      });
    } else if (op == 'CRONOGRAMA') {
      final d = await showDatePicker(
        context: context,
        initialDate: _fechaElegida.isBefore(ahora) ? ahora.add(const Duration(days: 1)) : _fechaElegida,
        firstDate: DateTime(ahora.year, ahora.month, ahora.day),
        lastDate: DateTime(2030),
      );
      if (d == null || !mounted) return;
      final t = await TimePickerHelper.seleccionarHora(
        context,
        horaInicial: _horaElegida,
      );
      if (!mounted) return;
      setState(() {
        _opcion = op;
        _fechaElegida = d;
        if (t != null) _horaElegida = t;
      });
    }
  }

  Future<void> _confirmarProgramacion() async {
    final s = widget.servicioCompletado;
    final fechaDestino = _fechaHoraFinal;

    // Validar días no laborables y conflictos de mantenimiento
    final validacion = await AgendaValidacionService.validarEnFirestore(
      fechaHoraVuelo: fechaDestino,
      dronAsignado: s.dron,
    );

    if (validacion.tieneAdvertencias && mounted) {
      final continuar = await showDialog<bool>(
        context: context,
        builder: (warnCtx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 22),
              SizedBox(width: 8),
              Expanded(child: Text('Advertencia de Fecha', style: TextStyle(fontSize: 16))),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (validacion.diaNoLaborable != null)
                Text('• Día no laborable: ${validacion.diaNoLaborable!.motivo}'),
              if (validacion.mantenimientosConflicto.isNotEmpty)
                Text(
                  '• Equipo en mantenimiento: ${validacion.mantenimientosConflicto.map((m) => m.nombreEquipo).join(', ')}',
                ),
              const SizedBox(height: 10),
              const Text('¿Deseas agendar la nueva programación en esta fecha igualmente?'),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(warnCtx, false), child: const Text('Cambiar')),
            ElevatedButton(onPressed: () => Navigator.pop(warnCtx, true), child: const Text('Sí, agendar')),
          ],
        ),
      );
      if (continuar != true) return;
    }

    setState(() => _guardando = true);
    try {
      final etiquetaOrigen =
          'Seguimiento automático del vuelo completado el ${DateFormat('dd/MM/yyyy').format(s.fecha)}';
      final nuevoServicio = ServicioModel(
        clienteId: s.clienteId,
        clienteNombre: s.clienteNombre,
        clienteCedula: s.clienteCedula,
        clienteTelefono: s.clienteTelefono,
        fincaUbicacion: s.fincaUbicacion,
        fecha: fechaDestino,
        hectareas: s.hectareas,
        cultivo: s.cultivo,
        tipoAplicacion: s.tipoAplicacion,
        productoQuimico: s.productoQuimico,
        precioPorHectarea: s.precioPorHectarea,
        precioTotal: s.precioTotal,
        estado: 'PROGRAMADO',
        pagado: false,
        totalAbonado: 0.0,
        notas: etiquetaOrigen,
        metodoPago: s.metodoPago,
        piloto: s.piloto,
        pilotoColorHex: s.pilotoColorHex,
        dron: s.dron,
      );

      final docRef = await FirebaseFirestore.instance
          .collection('servicios')
          .add(nuevoServicio.toMap());
      nuevoServicio.id = docRef.id;

      await ContabilidadAutoService.sincronizarServicio(nuevoServicio);
      await NotificationService.instance.programarRecordatorioVuelo(nuevoServicio);

      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Próximo vuelo programado para el ${DateFormat("EEE d 'de' MMM • hh:mm a", 'es_CO').format(fechaDestino)}',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al programar seguimiento: $e'),
            backgroundColor: AgroTheme.getError(context),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = AgroTheme.getPrimary(context);
    final text = AgroTheme.getText(context);
    final subtext = AgroTheme.getSubtext(context);
    final border = AgroTheme.getBorder(context);
    final s = widget.servicioCompletado;
    final fechaFmt = DateFormat("EEEE d 'de' MMMM, yyyy", 'es_CO').format(_fechaHoraFinal);

    return AlertDialog(
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: primary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.event_repeat_rounded, color: primary, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Reprogramación Automática',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold, color: text),
                ),
                Text(
                  '¿Agendar próxima aplicación para ${s.clienteNombre}?',
                  style: TextStyle(fontSize: 11.5, color: subtext),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: primary.withValues(alpha: 0.25)),
              ),
              child: Text(
                '${s.cultivo} • ${s.fincaUbicacion} • ${s.hectareas} Ha',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: text),
              ),
            ),
            const SizedBox(height: 14),
            _buildOpcionTile(
              id: '7_DIAS',
              icon: Icons.looks_one_outlined,
              titulo: 'Dentro de 7 días',
              subtitulo: 'Ciclo semanal estándar de aplicación',
              primary: primary,
              text: text,
              subtext: subtext,
              border: border,
            ),
            const SizedBox(height: 8),
            _buildOpcionTile(
              id: '15_DIAS',
              icon: Icons.date_range_outlined,
              titulo: 'Dentro de 15 días',
              subtitulo: 'Ciclo quincenal de refuerzo',
              primary: primary,
              text: text,
              subtext: subtext,
              border: border,
            ),
            const SizedBox(height: 8),
            _buildOpcionTile(
              id: 'ALEATORIO',
              icon: Icons.shuffle_rounded,
              titulo: 'Aleatorio en el mes',
              subtitulo: 'Elige un día disponible automáticamente (evita no laborables)',
              primary: primary,
              text: text,
              subtext: subtext,
              border: border,
            ),
            const SizedBox(height: 8),
            _buildOpcionTile(
              id: 'CRONOGRAMA',
              icon: Icons.calendar_month_outlined,
              titulo: 'Elegir en el cronograma',
              subtitulo: 'Selecciona fecha y hora exacta en el calendario',
              primary: primary,
              text: text,
              subtext: subtext,
              border: border,
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: border.withValues(alpha: 0.5)),
              ),
              child: Row(
                children: [
                  Icon(Icons.event_available_rounded, color: primary, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Nueva fecha programada:', style: TextStyle(fontSize: 11, color: subtext)),
                        Text(
                          '${fechaFmt[0].toUpperCase()}${fechaFmt.substring(1)} • ${_horaElegida.format(context)}',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: text),
                        ),
                      ],
                    ),
                  ),
                  if (_opcion == 'ALEATORIO')
                    IconButton(
                      tooltip: 'Sortear otra fecha',
                      icon: Icon(Icons.refresh_rounded, color: primary, size: 19),
                      onPressed: () => _seleccionarOpcion('ALEATORIO'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _guardando ? null : () => Navigator.pop(context, false),
          child: const Text('Ahora no'),
        ),
        ElevatedButton.icon(
          onPressed: _guardando ? null : _confirmarProgramacion,
          icon: _guardando
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.check, size: 16),
          label: const Text('Programar'),
        ),
      ],
    );
  }

  Widget _buildOpcionTile({
    required String id,
    required IconData icon,
    required String titulo,
    required String subtitulo,
    required Color primary,
    required Color text,
    required Color subtext,
    required Color border,
  }) {
    final sel = _opcion == id;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _seleccionarOpcion(id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: sel ? primary.withValues(alpha: 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: sel ? primary : border.withValues(alpha: 0.55),
            width: sel ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: sel ? primary : subtext),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titulo,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                      color: sel ? primary : text,
                    ),
                  ),
                  Text(subtitulo, style: TextStyle(fontSize: 11, color: subtext)),
                ],
              ),
            ),
            Icon(
              sel ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 18,
              color: sel ? primary : subtext,
            ),
          ],
        ),
      ),
    );
  }
}
