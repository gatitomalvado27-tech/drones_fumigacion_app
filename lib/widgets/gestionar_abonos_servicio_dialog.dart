import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/servicio_model.dart';
import '../models/transaccion_model.dart';
import '../services/contabilidad_auto_service.dart';
import '../services/firestore_cache_service.dart';
import '../theme/agro_theme.dart';

class GestionarAbonosServicioDialog extends StatefulWidget {
  final ServicioModel servicio;

  const GestionarAbonosServicioDialog({
    super.key,
    required this.servicio,
  });

  static Future<bool?> mostrar(BuildContext context, ServicioModel servicio) {
    return showDialog<bool>(
      context: context,
      builder: (_) => GestionarAbonosServicioDialog(servicio: servicio),
    );
  }

  @override
  State<GestionarAbonosServicioDialog> createState() =>
      _GestionarAbonosServicioDialogState();
}

class _GestionarAbonosServicioDialogState
    extends State<GestionarAbonosServicioDialog> {
  final NumberFormat _currencyFormat = NumberFormat.currency(
    locale: 'es_CO',
    symbol: '\$',
    decimalDigits: 0,
  );

  late TextEditingController _totalAbonadoCtrl;
  late String _metodoPago;
  bool _procesando = false;

  @override
  void initState() {
    super.initState();
    _totalAbonadoCtrl = TextEditingController(
      text: widget.servicio.totalAbonado.toStringAsFixed(0),
    );
    _metodoPago = TransaccionModel.metodosPagoMap
            .containsKey(widget.servicio.metodoPago)
        ? widget.servicio.metodoPago
        : 'EFECTIVO';
  }

  @override
  void dispose() {
    _totalAbonadoCtrl.dispose();
    super.dispose();
  }

  double _limpiarNumero(String raw) {
    return double.tryParse(raw.replaceAll('.', '').replaceAll(',', '').trim()) ??
        -1;
  }

  Future<void> _editarTransaccionIndividual(TransaccionModel t) async {
    if (widget.servicio.id == null || t.id == null) return;
    final ctrl = TextEditingController(text: t.monto.toStringAsFixed(0));
    String metodo = TransaccionModel.metodosPagoMap.containsKey(t.metodoPago)
        ? t.metodoPago
        : 'EFECTIVO';

    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Cambiar cifra del abono', style: TextStyle(fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Nueva cifra del abono (\$)',
                  prefixText: '\$ ',
                  helperText: 'Si pones 0 se eliminará este abono',
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: metodo,
                decoration: const InputDecoration(labelText: 'Cuenta / Método'),
                items: TransaccionModel.metodosPagoMap.entries
                    .map(
                      (e) => DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value, style: const TextStyle(fontSize: 12.5)),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setDlgState(() => metodo = v ?? 'EFECTIVO'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );

    if (confirmar != true) {
      ctrl.dispose();
      return;
    }

    final nuevoMonto = _limpiarNumero(ctrl.text);
    ctrl.dispose();
    if (nuevoMonto < 0) return;

    setState(() => _procesando = true);
    try {
      await ContabilidadAutoService.editarAbonoTransaccionServicio(
        servicioId: widget.servicio.id!,
        transaccionId: t.id!,
        nuevoMonto: nuevoMonto,
        nuevoMetodoPago: metodo,
      );
      final delta = nuevoMonto - t.monto;
      final calc = ContabilidadAutoService.calcularEstadoAbono(
        montoTotal: widget.servicio.precioTotal,
        nuevoAbonado: widget.servicio.totalAbonado + delta,
      );
      widget.servicio.totalAbonado = calc.totalAbonado;
      widget.servicio.pagado = calc.pagado;
      _totalAbonadoCtrl.text = calc.totalAbonado.toStringAsFixed(0);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cifra del abono corregida y sincronizada en Contabilidad.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  Future<void> _eliminarTransaccionIndividual(TransaccionModel t) async {
    if (widget.servicio.id == null || t.id == null) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quitar este abono'),
        content: Text(
          '¿Deseas eliminar el abono de ${_currencyFormat.format(t.monto)}?\n\n'
          'Se descontará automáticamente de Caja y el saldo pendiente del cliente aumentará en esa misma cifra.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AgroTheme.getError(ctx),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Quitar abono'),
          ),
        ],
      ),
    );

    if (ok != true) return;

    setState(() => _procesando = true);
    try {
      await ContabilidadAutoService.eliminarAbonoTransaccionServicio(
        servicioId: widget.servicio.id!,
        transaccionId: t.id!,
      );
      final calc = ContabilidadAutoService.calcularEstadoAbono(
        montoTotal: widget.servicio.precioTotal,
        nuevoAbonado: widget.servicio.totalAbonado - t.monto,
      );
      widget.servicio.totalAbonado = calc.totalAbonado;
      widget.servicio.pagado = calc.pagado;
      _totalAbonadoCtrl.text = calc.totalAbonado.toStringAsFixed(0);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Abono eliminado y contabilidad actualizada.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  Future<void> _guardarAjusteTotal(double nuevoTotal) async {
    if (widget.servicio.id == null) return;
    if (nuevoTotal < 0 || nuevoTotal > widget.servicio.precioTotal + 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Ingresa una cifra entre \$0 y ${_currencyFormat.format(widget.servicio.precioTotal)}.',
          ),
          backgroundColor: AgroTheme.getError(context),
        ),
      );
      return;
    }

    setState(() => _procesando = true);
    try {
      await ContabilidadAutoService.ajustarTotalAbonadoServicio(
        servicio: widget.servicio,
        nuevoTotalAbonado: nuevoTotal,
        metodoPago: _metodoPago,
      );
      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              nuevoTotal <= 0
                  ? 'Abonos eliminados (\$0). La cuenta volvió a saldo completo en Cartera.'
                  : 'Total abonado actualizado a ${_currencyFormat.format(nuevoTotal)} en Caja y Cartera.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.servicio;
    final primary = AgroTheme.getPrimary(context);
    final text = AgroTheme.getText(context);
    final subtext = AgroTheme.getSubtext(context);
    final border = AgroTheme.getBorder(context);
    final errorColor = AgroTheme.getError(context);

    return AlertDialog(
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.orangeAccent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.price_change_outlined, color: Colors.orangeAccent, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Corregir o Quitar Abono',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: text),
                ),
                Text(
                  '${s.clienteNombre} • ${s.cultivo} (${s.hectareas} Ha)',
                  style: TextStyle(fontSize: 11.5, color: subtext),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // RESUMEN ACTUAL
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: border.withValues(alpha: 0.5)),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Valor Total del Vuelo:', style: TextStyle(fontSize: 12, color: subtext)),
                        Text(
                          _currencyFormat.format(s.precioTotal),
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: text),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Total Abonado Actual:', style: TextStyle(fontSize: 12, color: Colors.green)),
                        Text(
                          _currencyFormat.format(s.totalAbonado),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.green),
                        ),
                      ],
                    ),
                    const Divider(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Saldo Pendiente:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: text)),
                        Text(
                          _currencyFormat.format(s.saldoPendiente),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.orangeAccent),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // LISTA DE ABONOS REGISTRADOS EN CAJA PARA ESTE VUELO
              if (s.id != null)
                StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirestoreCacheService.instance.collectionStream('transacciones'),
                  initialData: FirestoreCacheService.instance.lastSnapshot('transacciones'),
                  builder: (context, snap) {
                    final docs = (snap.data?.docs ?? [])
                        .map((d) => TransaccionModel.fromMap(d.id, d.data()))
                        .where((t) => t.servicioId == s.id && t.tipo == 'INGRESO')
                        .toList()
                      ..sort((a, b) => b.fecha.compareTo(a.fecha));

                    if (docs.isEmpty) return const SizedBox.shrink();

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ABONOS INDIVIDUALES EN CAJA (${docs.length})',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: primary),
                        ),
                        const SizedBox(height: 6),
                        for (final t in docs)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: border.withValues(alpha: 0.5)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _currencyFormat.format(t.monto),
                                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: text),
                                      ),
                                      Text(
                                        '${DateFormat('dd/MM/yyyy').format(t.fecha)} • ${TransaccionModel.nombreMetodo(t.metodoPago)}',
                                        style: TextStyle(fontSize: 10.5, color: subtext),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Cambiar cifra',
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(Icons.edit_outlined, size: 18, color: primary),
                                  onPressed: _procesando ? null : () => _editarTransaccionIndividual(t),
                                ),
                                IconButton(
                                  tooltip: 'Quitar abono',
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(Icons.delete_outline, size: 18, color: errorColor),
                                  onPressed: _procesando ? null : () => _eliminarTransaccionIndividual(t),
                                ),
                              ],
                            ),
                          ),
                        const Divider(height: 18),
                      ],
                    );
                  },
                ),

              // AJUSTE DIRECTO DE LA CIFRA TOTAL ABONADA
              Text(
                'CORREGIR CIFRA TOTAL ABONADA',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: primary),
              ),
              const SizedBox(height: 4),
              Text(
                'Escribe el valor real abonado (o \$0 para quitar todo el abono). Se ajustará automáticamente tanto en Caja como en Cuentas por Cobrar.',
                style: TextStyle(fontSize: 11, color: subtext),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _totalAbonadoCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Cifra real abonada (\$)',
                  prefixText: '\$ ',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _metodoPago,
                decoration: const InputDecoration(
                  labelText: 'Cuenta / Método para el ajuste',
                  isDense: true,
                ),
                items: TransaccionModel.metodosPagoMap.entries
                    .map(
                      (e) => DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value, style: const TextStyle(fontSize: 12.5)),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _metodoPago = v ?? 'EFECTIVO'),
              ),
              if (s.totalAbonado > 0) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: errorColor,
                      side: BorderSide(color: errorColor.withValues(alpha: 0.7)),
                    ),
                    icon: const Icon(Icons.money_off_csred_outlined, size: 17),
                    label: const Text(
                      'Quitar todo el abono (Dejar en \$0)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    onPressed: _procesando
                        ? null
                        : () async {
                            final confirmar = await showDialog<bool>(
                              context: context,
                              builder: (cCtx) => AlertDialog(
                                title: const Text('¿Quitar todo el abono?'),
                                content: Text(
                                  'Se eliminarán los ${_currencyFormat.format(s.totalAbonado)} abonados en Caja y el cliente ${s.clienteNombre} quedará debiendo la totalidad (${_currencyFormat.format(s.precioTotal)}).',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(cCtx, false),
                                    child: const Text('Cancelar'),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: errorColor,
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: () => Navigator.pop(cCtx, true),
                                    child: const Text('Sí, quitar abono'),
                                  ),
                                ],
                              ),
                            );
                            if (confirmar == true) {
                              _guardarAjusteTotal(0.0);
                            }
                          },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _procesando ? null : () => Navigator.pop(context, false),
          child: const Text('Cerrar'),
        ),
        ElevatedButton.icon(
          onPressed: _procesando
              ? null
              : () => _guardarAjusteTotal(_limpiarNumero(_totalAbonadoCtrl.text)),
          icon: _procesando
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.check, size: 16),
          label: const Text('Guardar cifra'),
        ),
      ],
    );
  }
}
