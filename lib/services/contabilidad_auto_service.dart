import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../models/servicio_model.dart';
import 'notification_service.dart';

/// Motor de contabilidad automática para los vuelos (servicios), deudas y anticipos.
///
/// Mantiene `transacciones`, `servicios`, `deudas` y `clientes` sincronizados:
/// - Vuelo programado sin pago  -> queda automáticamente en Cuentas por Cobrar.
/// - Vuelo marcado como pagado  -> genera el INGRESO faltante en caja (origen AUTO).
/// - Vuelo desmarcado de pagado -> revierte solo los ingresos automáticos.
/// - Edición/eliminación de abonos -> ajusta simultáneamente Caja (`transacciones`) y Cartera (`servicios` / `deudas`).
class ContabilidadAutoService {
  ContabilidadAutoService._();

  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  static const String origenAuto = 'AUTO';

  /// Cálculo puro del estado de pago de un servicio o deuda tras cambiar la cifra abonada.
  /// Facilita pruebas unitarias y evita inconsistencias de redondeo.
  static ({double totalAbonado, bool pagado, double saldoPendiente})
      calcularEstadoAbono({
    required double montoTotal,
    required double nuevoAbonado,
  }) {
    final totalSeguro = montoTotal < 0 ? 0.0 : montoTotal;
    final abonadoClamped = nuevoAbonado.clamp(0.0, totalSeguro);
    final pagado = totalSeguro > 0 && abonadoClamped >= (totalSeguro - 1.0);
    final abonadoFinal = pagado ? totalSeguro : abonadoClamped;
    final saldo = (totalSeguro - abonadoFinal).clamp(0.0, double.infinity);
    return (
      totalAbonado: abonadoFinal,
      pagado: pagado,
      saldoPendiente: saldo,
    );
  }

  /// Sincroniza la contabilidad de un servicio según su estado y bandera de pago.
  /// Es idempotente: puede llamarse varias veces sin duplicar movimientos.
  static Future<void> sincronizarServicio(ServicioModel s) async {
    final id = s.id;
    if (id == null) return;

    try {
      final servicioRef = _db.collection('servicios').doc(id);
      final snapTrans = await _db
          .collection('transacciones')
          .where('servicioId', isEqualTo: id)
          .get();

      // 1. CANCELADO: anular todo
      if (s.estado == 'CANCELADO') {
        final batch = _db.batch();
        for (final doc in snapTrans.docs) {
          batch.delete(doc.reference);
        }
        batch.update(servicioRef, {'pagado': false, 'totalAbonado': 0.0});
        await batch.commit();
        s.pagado = false;
        s.totalAbonado = 0.0;
        await NotificationService.instance.cancelarRecordatorioVuelo(id);
        return;
      }

      double ingresado = 0;
      final List<QueryDocumentSnapshot<Map<String, dynamic>>> automaticas = [];
      for (final doc in snapTrans.docs) {
        final data = doc.data();
        if (data['tipo'] != 'INGRESO') continue;
        ingresado += ((data['monto'] ?? 0) as num).toDouble();
        if (data['origen'] == origenAuto) automaticas.add(doc);
      }

      if (s.pagado) {
        // 2. PAGADO: registrar en caja lo que falte (respetando abonos/anticipos ya aplicados)
        final cubierto = ingresado > s.totalAbonado ? ingresado : s.totalAbonado;
        final faltante = s.precioTotal - cubierto;
        if (faltante > 1.0) {
          await _db.collection('transacciones').add({
            'tipo': 'INGRESO',
            'categoria': 'SERVICIO',
            'monto': faltante,
            'descripcion': 'Fumigación ${s.cultivo} (${s.hectareas} Ha) - ${s.clienteNombre}',
            'fecha': DateTime.now().toIso8601String(),
            'clienteNombre': s.clienteNombre,
            'servicioId': id,
            'metodoPago': s.metodoPago,
            'origen': origenAuto,
          });
        }
        if ((s.totalAbonado - s.precioTotal).abs() > 0.5) {
          await servicioRef.update({'totalAbonado': s.precioTotal});
          s.totalAbonado = s.precioTotal;
        }
      } else if (automaticas.isNotEmpty) {
        // 3. DESMARCADO como pagado: revertir solo ingresos automáticos
        final batch = _db.batch();
        double revertido = 0;
        for (final doc in automaticas) {
          revertido += ((doc.data()['monto'] ?? 0) as num).toDouble();
          batch.delete(doc.reference);
        }
        final nuevoAbonado = (ingresado - revertido).clamp(0.0, double.infinity);
        batch.update(servicioRef, {'totalAbonado': nuevoAbonado});
        await batch.commit();
        s.totalAbonado = nuevoAbonado;
      }
    } catch (e) {
      debugPrint('Error sincronizando contabilidad del servicio $id: $e');
    }
  }

  /// Aplica una diferencia (`deltaMonto`) sobre el `totalAbonado` de un servicio
  /// cuando se edita o elimina un movimiento de ingreso en Contabilidad.
  static Future<void> aplicarDeltaAbonoServicio({
    required String servicioId,
    required double deltaMonto,
  }) async {
    if (servicioId.isEmpty) return;
    final docRef = _db.collection('servicios').doc(servicioId);
    final snap = await docRef.get();
    if (!snap.exists || snap.data() == null) return;

    final data = snap.data()!;
    final precioTotal = ((data['precioTotal'] ?? 0) as num).toDouble();
    final pagadoActual = data['pagado'] == true;
    final abonadoActual = data['totalAbonado'] != null
        ? (data['totalAbonado'] as num).toDouble()
        : (pagadoActual ? precioTotal : 0.0);

    final calc = calcularEstadoAbono(
      montoTotal: precioTotal,
      nuevoAbonado: abonadoActual + deltaMonto,
    );

    await docRef.update({
      'totalAbonado': calc.totalAbonado,
      'pagado': calc.pagado,
    });
  }

  /// Edita la cifra (y opcionalmente el método de pago) de un abono individual
  /// registrado en `transacciones` y actualiza de inmediato el vuelo asociado.
  static Future<void> editarAbonoTransaccionServicio({
    required String servicioId,
    required String transaccionId,
    required double nuevoMonto,
    String? nuevoMetodoPago,
  }) async {
    final transRef = _db.collection('transacciones').doc(transaccionId);
    final transSnap = await transRef.get();
    if (!transSnap.exists || transSnap.data() == null) return;

    final montoAnterior = ((transSnap.data()!['monto'] ?? 0) as num).toDouble();
    if (nuevoMonto <= 0) {
      await eliminarAbonoTransaccionServicio(
        servicioId: servicioId,
        transaccionId: transaccionId,
      );
      return;
    }

    await transRef.update({
      'monto': nuevoMonto,
      if (nuevoMetodoPago != null && nuevoMetodoPago.isNotEmpty)
        'metodoPago': nuevoMetodoPago,
    });

    await aplicarDeltaAbonoServicio(
      servicioId: servicioId,
      deltaMonto: nuevoMonto - montoAnterior,
    );
  }

  /// Elimina un abono individual de `transacciones` y descuenta su valor del vuelo.
  static Future<void> eliminarAbonoTransaccionServicio({
    required String servicioId,
    required String transaccionId,
  }) async {
    final transRef = _db.collection('transacciones').doc(transaccionId);
    final transSnap = await transRef.get();
    if (!transSnap.exists || transSnap.data() == null) return;

    final montoAnterior = ((transSnap.data()!['monto'] ?? 0) as num).toDouble();
    await transRef.delete();

    await aplicarDeltaAbonoServicio(
      servicioId: servicioId,
      deltaMonto: -montoAnterior,
    );
  }

  /// Ajusta directamente el total abonado de un vuelo a una cifra exacta (o a $0 para quitar todo),
  /// sincronizando los ingresos en `transacciones` (Caja/Bancos) para que no haya descuadres.
  static Future<void> ajustarTotalAbonadoServicio({
    required ServicioModel servicio,
    required double nuevoTotalAbonado,
    String? metodoPago,
  }) async {
    final id = servicio.id;
    if (id == null || id.isEmpty) return;

    final calc = calcularEstadoAbono(
      montoTotal: servicio.precioTotal,
      nuevoAbonado: nuevoTotalAbonado,
    );
    final metodo = (metodoPago != null && metodoPago.isNotEmpty)
        ? metodoPago
        : (servicio.metodoPago.isNotEmpty ? servicio.metodoPago : 'EFECTIVO');

    final snapTrans = await _db
        .collection('transacciones')
        .where('servicioId', isEqualTo: id)
        .get();

    final ingresosDocs = snapTrans.docs
        .where((d) => (d.data()['tipo'] ?? 'INGRESO') == 'INGRESO')
        .toList();

    // Ordenar del más reciente al más antiguo para recortar/ajustar en orden lógico
    ingresosDocs.sort((a, b) {
      final fa = DateTime.tryParse((a.data()['fecha'] ?? '').toString()) ?? DateTime(2000);
      final fb = DateTime.tryParse((b.data()['fecha'] ?? '').toString()) ?? DateTime(2000);
      return fb.compareTo(fa);
    });

    final batch = _db.batch();

    if (calc.totalAbonado <= 0) {
      // Quitar todos los ingresos en caja asociados a este servicio
      for (final doc in ingresosDocs) {
        batch.delete(doc.reference);
      }
    } else {
      final double delta = calc.totalAbonado - servicio.totalAbonado;

      if (ingresosDocs.isEmpty) {
        // Si no había transacciones vinculadas y está subiendo el abono, registrar la diferencia en caja
        if (delta > 0.5) {
          final newRef = _db.collection('transacciones').doc();
          batch.set(newRef, {
            'tipo': 'INGRESO',
            'categoria': 'SERVICIO',
            'monto': delta,
            'descripcion':
                '${calc.pagado ? "Pago" : "Abono"} Fumigación ${servicio.cultivo} (${servicio.hectareas} Ha) - ${servicio.clienteNombre} (Ajuste contable)',
            'fecha': DateTime.now().toIso8601String(),
            'clienteNombre': servicio.clienteNombre,
            'servicioId': id,
            'metodoPago': metodo,
          });
        }
      } else if (ingresosDocs.length == 1 &&
          (servicio.totalAbonado - ((ingresosDocs.first.data()['monto'] ?? 0) as num).toDouble()).abs() <= 1.0) {
        // Caso más común: 1 único abono/pago registrado -> actualizar su cifra directamente
        batch.update(ingresosDocs.first.reference, {
          'monto': calc.totalAbonado,
          'metodoPago': metodo,
        });
      } else if (delta < -0.5) {
        // Reducción de cifra abonada: descontar de los ingresos más recientes en caja
        double porDescontar = -delta;
        for (final doc in ingresosDocs) {
          if (porDescontar <= 0.5) break;
          final montoDoc = ((doc.data()['monto'] ?? 0) as num).toDouble();
          if (montoDoc <= porDescontar + 0.5) {
            batch.delete(doc.reference);
            porDescontar -= montoDoc;
          } else {
            batch.update(doc.reference, {'monto': montoDoc - porDescontar});
            porDescontar = 0;
          }
        }
      } else if (delta > 0.5) {
        // Aumento de cifra abonada: registrar ingreso complementario en caja
        final newRef = _db.collection('transacciones').doc();
        batch.set(newRef, {
          'tipo': 'INGRESO',
          'categoria': 'SERVICIO',
          'monto': delta,
          'descripcion':
              'Ajuste Abono Fumigación ${servicio.cultivo} (${servicio.hectareas} Ha) - ${servicio.clienteNombre}',
          'fecha': DateTime.now().toIso8601String(),
          'clienteNombre': servicio.clienteNombre,
          'servicioId': id,
          'metodoPago': metodo,
        });
      }
    }

    batch.update(_db.collection('servicios').doc(id), {
      'totalAbonado': calc.totalAbonado,
      'pagado': calc.pagado,
      'metodoPago': metodo,
    });

    await batch.commit();
    servicio.totalAbonado = calc.totalAbonado;
    servicio.pagado = calc.pagado;
    servicio.metodoPago = metodo;
  }

  /// Aplica una diferencia (`deltaMonto`) sobre una deuda directa cuando se edita
  /// o elimina una transacción `ABONO_DEUDA` en Contabilidad.
  static Future<void> aplicarDeltaAbonoDeuda({
    required String deudaId,
    required double deltaMonto,
  }) async {
    if (deudaId.isEmpty) return;
    final docRef = _db.collection('deudas').doc(deudaId);
    final snap = await docRef.get();
    if (!snap.exists || snap.data() == null) return;

    final data = snap.data()!;
    final montoTotal = ((data['montoTotal'] ?? 0) as num).toDouble();
    final abonosActuales = ((data['abonos'] ?? 0) as num).toDouble();

    final calc = calcularEstadoAbono(
      montoTotal: montoTotal,
      nuevoAbonado: abonosActuales + deltaMonto,
    );

    await docRef.update({
      'abonos': calc.totalAbonado,
      'pagada': calc.pagado,
    });
  }

  /// Ajusta o elimina (dejando en $0) el abono acumulado de una deuda directa
  /// y sincroniza los movimientos `ABONO_DEUDA` en `transacciones` (Caja).
  static Future<void> ajustarAbonoDeudaDirecta({
    required String deudaId,
    required String clienteNombre,
    required String concepto,
    required double montoTotalDeuda,
    required double abonoAnterior,
    required double nuevoTotalAbonado,
    String metodoPago = 'EFECTIVO',
  }) async {
    if (deudaId.isEmpty) return;

    final calc = calcularEstadoAbono(
      montoTotal: montoTotalDeuda,
      nuevoAbonado: nuevoTotalAbonado,
    );
    final delta = calc.totalAbonado - abonoAnterior;

    // Buscar transacciones vinculadas por deudaId o por coincidencia legado (ABONO_DEUDA + cliente + concepto)
    final snapCat = await _db
        .collection('transacciones')
        .where('categoria', isEqualTo: 'ABONO_DEUDA')
        .get();

    final nombreNorm = clienteNombre.trim().toLowerCase();
    final conceptoNorm = concepto.trim().toLowerCase();
    final docsRelacionados = snapCat.docs.where((d) {
      final data = d.data();
      if (data['deudaId'] == deudaId) return true;
      final cli = (data['clienteNombre'] ?? '').toString().trim().toLowerCase();
      final desc = (data['descripcion'] ?? '').toString().toLowerCase();
      return cli == nombreNorm && (conceptoNorm.isEmpty || desc.contains(conceptoNorm));
    }).toList();

    docsRelacionados.sort((a, b) {
      final fa = DateTime.tryParse((a.data()['fecha'] ?? '').toString()) ?? DateTime(2000);
      final fb = DateTime.tryParse((b.data()['fecha'] ?? '').toString()) ?? DateTime(2000);
      return fb.compareTo(fa);
    });

    final batch = _db.batch();

    if (calc.totalAbonado <= 0) {
      for (final doc in docsRelacionados) {
        batch.delete(doc.reference);
      }
    } else if (docsRelacionados.length == 1 &&
        (abonoAnterior - ((docsRelacionados.first.data()['monto'] ?? 0) as num).toDouble()).abs() <= 1.0) {
      batch.update(docsRelacionados.first.reference, {
        'monto': calc.totalAbonado,
        'deudaId': deudaId,
        'metodoPago': metodoPago,
      });
    } else if (delta < -0.5) {
      double porDescontar = -delta;
      for (final doc in docsRelacionados) {
        if (porDescontar <= 0.5) break;
        final montoDoc = ((doc.data()['monto'] ?? 0) as num).toDouble();
        if (montoDoc <= porDescontar + 0.5) {
          batch.delete(doc.reference);
          porDescontar -= montoDoc;
        } else {
          batch.update(doc.reference, {
            'monto': montoDoc - porDescontar,
            'deudaId': deudaId,
          });
          porDescontar = 0;
        }
      }
    } else if (delta > 0.5) {
      final newRef = _db.collection('transacciones').doc();
      batch.set(newRef, {
        'tipo': 'INGRESO',
        'categoria': 'ABONO_DEUDA',
        'monto': delta,
        'descripcion': 'Ajuste Abono Deuda [$concepto] - $clienteNombre',
        'fecha': DateTime.now().toIso8601String(),
        'clienteNombre': clienteNombre,
        'deudaId': deudaId,
        'metodoPago': metodoPago,
      });
    }

    batch.update(_db.collection('deudas').doc(deudaId), {
      'abonos': calc.totalAbonado,
      'pagada': calc.pagado,
    });

    await batch.commit();
  }

  /// Ajusta o quita el Saldo a Favor (Anticipos) de un cliente y sincroniza Caja (`ANTICIPO_CLIENTE`).
  static Future<void> ajustarSaldoAFavorCliente({
    required String clienteId,
    required String clienteNombre,
    required double saldoAnterior,
    required double nuevoSaldo,
    bool ajustarCaja = true,
    String metodoPago = 'EFECTIVO',
  }) async {
    final saldoFinal = nuevoSaldo < 0 ? 0.0 : nuevoSaldo;
    final col = _db.collection('clientes');

    DocumentReference<Map<String, dynamic>>? clienteRef;
    if (clienteId.isNotEmpty) {
      final snap = await col.doc(clienteId).get();
      if (snap.exists) clienteRef = snap.reference;
    }
    if (clienteRef == null) {
      final allSnap = await col.get();
      final busq = clienteNombre.trim().toLowerCase();
      for (final d in allSnap.docs) {
        final nom = (d.data()['nombre'] ?? '').toString().trim().toLowerCase();
        if (nom == busq) {
          clienteRef = d.reference;
          break;
        }
      }
    }
    if (clienteRef != null) {
      await clienteRef.update({'saldoAFavor': saldoFinal});
    }

    if (!ajustarCaja) return;

    final delta = saldoFinal - saldoAnterior;
    if (delta.abs() <= 0.5) return;

    if (delta < -0.5) {
      final snapAnt = await _db
          .collection('transacciones')
          .where('categoria', isEqualTo: 'ANTICIPO_CLIENTE')
          .get();
      final busq = clienteNombre.trim().toLowerCase();
      final docsCliente = snapAnt.docs.where((d) {
        final cli = (d.data()['clienteNombre'] ?? '').toString().trim().toLowerCase();
        return cli == busq;
      }).toList()
        ..sort((a, b) {
          final fa = DateTime.tryParse((a.data()['fecha'] ?? '').toString()) ?? DateTime(2000);
          final fb = DateTime.tryParse((b.data()['fecha'] ?? '').toString()) ?? DateTime(2000);
          return fb.compareTo(fa);
        });

      final batch = _db.batch();
      double porDescontar = -delta;
      for (final doc in docsCliente) {
        if (porDescontar <= 0.5) break;
        final m = ((doc.data()['monto'] ?? 0) as num).toDouble();
        if (m <= porDescontar + 0.5) {
          batch.delete(doc.reference);
          porDescontar -= m;
        } else {
          batch.update(doc.reference, {'monto': m - porDescontar});
          porDescontar = 0;
        }
      }
      await batch.commit();
    } else if (delta > 0.5) {
      await _db.collection('transacciones').add({
        'tipo': 'INGRESO',
        'categoria': 'ANTICIPO_CLIENTE',
        'monto': delta,
        'descripcion': 'Ajuste Anticipo / Saldo a favor - $clienteNombre',
        'fecha': DateTime.now().toIso8601String(),
        'clienteNombre': clienteNombre,
        'metodoPago': metodoPago,
      });
    }
  }

  /// Incrementa (o ajusta) el Saldo a Favor de un cliente en la colección `clientes`.
  /// Si el cliente aún no existe como documento en `clientes`, lo crea automáticamente.
  static Future<void> sumarSaldoAFavorCliente({
    required String clienteId,
    required String clienteNombre,
    String clienteCedula = '',
    required String clienteTelefono,
    required String fincaUbicacion,
    required String cultivo,
    required double montoExcedente,
  }) async {
    if (montoExcedente <= 0) return;
    final col = _db.collection('clientes');

    if (clienteId.isNotEmpty) {
      final docRef = col.doc(clienteId);
      final snap = await docRef.get();
      if (snap.exists && snap.data() != null) {
        final actual = ((snap.data()!['saldoAFavor'] ?? 0) as num).toDouble();
        await docRef.update({
          'saldoAFavor': actual + montoExcedente,
          if (clienteCedula.isNotEmpty) 'cedula': clienteCedula,
        });
        return;
      }
    }

    // Buscar por nombre exacto (case-insensitive)
    final allSnap = await col.get();
    final busq = clienteNombre.trim().toLowerCase();
    for (final d in allSnap.docs) {
      final nom = (d.data()['nombre'] ?? '').toString().trim().toLowerCase();
      if (nom == busq) {
        final actual = ((d.data()['saldoAFavor'] ?? 0) as num).toDouble();
        await d.reference.update({
          'saldoAFavor': actual + montoExcedente,
          if (clienteCedula.isNotEmpty && (d.data()['cedula'] ?? '').toString().isEmpty)
            'cedula': clienteCedula,
        });
        return;
      }
    }

    // Si no existía en `clientes`, crearlo con el saldo a favor
    await col.add({
      'nombre': clienteNombre.trim(),
      'cedula': clienteCedula.trim(),
      'telefono': clienteTelefono.trim(),
      'ubicacion': fincaUbicacion.trim(),
      'cultivoPrincipal': cultivo.trim(),
      'activo': true,
      'saldoAFavor': montoExcedente,
    });
  }

  /// Descuenta saldo a favor del cliente cuando se aplica a una nueva programación o servicio existente.
  static Future<double> descontarSaldoAFavorCliente({
    required String clienteId,
    required String clienteNombre,
    required double montoAAplicar,
  }) async {
    if (montoAAplicar <= 0) return 0.0;
    final col = _db.collection('clientes');

    DocumentSnapshot<Map<String, dynamic>>? targetDoc;
    if (clienteId.isNotEmpty) {
      final snap = await col.doc(clienteId).get();
      if (snap.exists) targetDoc = snap;
    }

    if (targetDoc == null) {
      final allSnap = await col.get();
      final busq = clienteNombre.trim().toLowerCase();
      for (final d in allSnap.docs) {
        final nom = (d.data()['nombre'] ?? '').toString().trim().toLowerCase();
        if (nom == busq) {
          targetDoc = d;
          break;
        }
      }
    }

    if (targetDoc == null || targetDoc.data() == null) return 0.0;
    final disponible = ((targetDoc.data()!['saldoAFavor'] ?? 0) as num).toDouble();
    if (disponible <= 0) return 0.0;

    final aplicado = montoAAplicar > disponible ? disponible : montoAAplicar;
    final restante = (disponible - aplicado).clamp(0.0, double.infinity);
    await targetDoc.reference.update({'saldoAFavor': restante});
    return aplicado;
  }

  /// Cambia el estado de un vuelo y aplica automáticamente sus efectos contables
  /// y de recordatorios.
  static Future<void> cambiarEstado(ServicioModel s, String nuevoEstado) async {
    final id = s.id;
    if (id == null) return;

    await _db.collection('servicios').doc(id).update({'estado': nuevoEstado});
    s.estado = nuevoEstado;

    if (nuevoEstado == 'PROGRAMADO') {
      await NotificationService.instance.programarRecordatorioVuelo(s);
    } else {
      await NotificationService.instance.cancelarRecordatorioVuelo(id);
    }

    await sincronizarServicio(s);
  }

  /// Elimina por completo un vuelo y todos sus registros asociados.
  static Future<void> eliminarServicio(String id) async {
    final snapTrans = await _db
        .collection('transacciones')
        .where('servicioId', isEqualTo: id)
        .get();

    final batch = _db.batch();
    for (final doc in snapTrans.docs) {
      batch.delete(doc.reference);
    }
    batch.delete(_db.collection('bitacoras_vuelo').doc(id));
    batch.delete(_db.collection('servicios').doc(id));
    await batch.commit();

    await NotificationService.instance.cancelarRecordatorioVuelo(id);
  }
}
