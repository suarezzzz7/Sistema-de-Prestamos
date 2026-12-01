package com.familia.prestamos.reporte;

import com.familia.prestamos.cliente.ClienteDtos.Cliente;
import com.familia.prestamos.prestamo.PrestamoDtos.*;
import org.openpdf.text.*;
import org.openpdf.text.pdf.PdfPCell;
import org.openpdf.text.pdf.PdfPTable;

import java.awt.Color;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;

import static com.familia.prestamos.reporte.Pdf.*;

/**
 * Hoja resumen del préstamo para el cliente: datos de las partes, condiciones, situación a la fecha,
 * cronograma (meses ya generados y proyección), pagos, cláusulas y firmas.
 * No muestra a los socios: el acuerdo entre familiares es interno.
 */
final class HojaPrestamoPdf {

    static final int MESES_PROYECTADOS = 6;

    record Titular(String nombre, String telefono) {}

    private HojaPrestamoPdf() {}

    static byte[] generar(Pdf.Encabezado enc, PrestamoDetalle d, Cliente cliente, Titular titular, LocalDate hoy,
                          BigDecimal factorMora) {
        PrestamoResumen p = d.resumen();
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        Document doc = Pdf.abrir(out, enc);
        try {
            doc.add(titulo("Hoja resumen de préstamo"));
            doc.add(subtitulo("Préstamo personal con pago mensual de intereses · Estado: " + estado(p.estado())
                    + " · Situación al " + fechaLarga(hoy)));

            // Partes
            doc.add(seccion("Datos del cliente y del prestamista"));
            doc.add(datos(3,
                    "Cliente", nombreCliente(cliente),
                    "DNI", texto(cliente.dni()),
                    "Teléfono", texto(cliente.telefono()),
                    "Dirección", texto(cliente.direccion()),
                    "Prestamista", titular.nombre(),
                    "Teléfono del prestamista", texto(titular.telefono())));

            // Condiciones
            BigDecimal interesMes = p.capitalTotal().multiply(p.tasaCliente()).setScale(2, RoundingMode.HALF_UP);
            // v2.4: la mora diaria es la tasa mensual ÷ 30 × TASA_MORA_FACTOR (1 = igual que la tasa).
            BigDecimal tasaDiaria = p.tasaCliente().multiply(BigDecimal.valueOf(100)).multiply(factorMora)
                    .divide(BigDecimal.valueOf(30), 4, RoundingMode.HALF_UP).stripTrailingZeros();
            doc.add(seccion("Condiciones iniciales del préstamo"));
            doc.add(datos(3,
                    "Monto prestado", soles(p.capitalTotal()),
                    "Tasa de interés mensual", tasa(p.tasaCliente()),
                    "Interés del primer mes", soles(interesMes),
                    "Fecha de desembolso", fecha(p.fechaDesembolso()),
                    "Primera fecha de cobro", fecha(p.fechaPrimerCobro()),
                    "Día de cobro", "Cada " + p.diaCobro() + " de cada mes",
                    "Modalidad", "Intereses mensuales; capital al final o en abonos",
                    "Mora por día de atraso", tasaDiaria.toPlainString() + " % del capital",
                    "Plazo", "Libre: termina al devolver el capital"));

            // Condiciones actuales: cambian con cada pago (capital devuelto, interés pagado, interés del mes)
            boolean activo = "ACTIVO".equals(p.estado());
            BigDecimal interesActual = p.capitalPendiente().multiply(p.tasaCliente()).setScale(2, RoundingMode.HALF_UP);
            int abonos = (int) d.pagos().stream()
                    .filter(pg -> "VIGENTE".equals(pg.estado()) && pg.aplicadoCapital().signum() > 0).count();
            doc.add(seccion("Condiciones actuales al " + fecha(hoy)));
            doc.add(datos(3,
                    "Capital que debe hoy", soles(p.capitalPendiente()),
                    "Capital devuelto", soles(p.capitalPagado()) + " de " + soles(p.capitalTotal())
                            + (abonos > 0 ? " (" + abonos + (abonos == 1 ? " abono)" : " abonos)") : ""),
                    "Interés mensual actual", activo ? soles(interesActual) + " (" + tasa(p.tasaCliente()) + " de "
                            + soles(p.capitalPendiente()) + ")" : "—",
                    "Interés pagado a la fecha", soles(p.interesPagado()),
                    "Próxima fecha de cobro", p.fechaProximoCobro() == null ? "—" : fecha(p.fechaProximoCobro()),
                    "Estado", estado(p.estado())));
            if (activo && p.capitalPagado().signum() > 0) {
                doc.add(nota("Por los abonos a capital, el interés de cada mes bajó de " + soles(interesMes) + " a "
                        + soles(interesActual) + "."));
            }
            boolean atrasado = p.diasAtraso() > 0;
            doc.add(cifras(
                    new String[]{"Capital pendiente", "Interés pendiente", "Mora a hoy", "Para ponerse al día", "Para cancelar todo"},
                    new String[]{soles(p.capitalPendiente()), soles(p.interesPendiente()), soles(p.moraProyectada()),
                            soles(p.totalParaPonerseAlDia()), soles(p.totalParaCancelar())},
                    new Color[]{null, null, p.moraProyectada().signum() > 0 ? ROJO : null, atrasado ? ROJO : null, null}));
            String prox = p.fechaProximoCobro() == null ? "Sin cobros pendientes."
                    : atrasado ? "Tiene " + p.diasAtraso() + (p.diasAtraso() == 1 ? " día" : " días")
                               + " de atraso desde el " + fecha(p.fechaProximoCobro()) + "."
                               : "Próxima fecha de cobro: " + fecha(p.fechaProximoCobro()) + ".";
            doc.add(nota(prox));

            // Cronograma
            doc.add(seccion("Cronograma de pagos"));
            doc.add(cronograma(p, d.periodos(), d.pagos(), hoy));
            if (activo && p.capitalPendiente().signum() > 0) {
                doc.add(nota("Los meses ya corridos muestran lo que de verdad se pagó, incluido el capital devuelto. "
                        + "Los meses \"Proyectado\" se calculan sobre el capital que debe hoy (" + soles(p.capitalPendiente())
                        + "): si devuelve más capital, el interés de los meses siguientes baja. Esta hoja se actualiza "
                        + "cada vez que se descarga."));
            }

            // Pagos
            doc.add(seccion("Pagos recibidos"));
            doc.add(pagos(d.pagos()));

            // Cláusulas
            doc.add(seccion("Condiciones generales"));
            doc.add(clausulas(p, factorMora));

            // Constancia y firmas
            Paragraph decl = new Paragraph("El cliente declara haber recibido la suma de " + soles(p.capitalTotal())
                    + " el " + fechaLarga(p.fechaDesembolso()) + " y conocer y aceptar las condiciones de este documento.",
                    F_TEXTO);
            decl.setSpacingBefore(10);
            doc.add(decl);
            doc.add(firmas(nombreCliente(cliente), cliente.dni(), titular.nombre()));
        } catch (DocumentException e) {
            throw new IllegalStateException("No se pudo generar el PDF", e);
        } finally {
            doc.close();
        }
        return out.toByteArray();
    }

    // ------------------------------------------------------------------ partes del documento

    /**
     * Mes a mes: lo que se cobró de interés, lo que se pagó y el capital que el cliente fue devolviendo,
     * con el capital que queda al final de cada mes. Después, los meses que vienen sobre el capital de hoy.
     */
    private static PdfPTable cronograma(PrestamoResumen p, List<Periodo> periodos, List<PagoHistorial> pagos, LocalDate hoy) {
        PdfPTable t = tabla(new float[]{7, 12, 13, 11, 10, 11, 12, 13, 11},
                "Mes", "Vence", "Capital al inicio", "Interés", "Mora / extra", "Interés pagado", "Capital devuelto",
                "Capital que queda", "Estado");
        // Capital devuelto en cada mes: el pago cae en el mes donde inicio <= fecha <= vencimiento (el primero que calce)
        BigDecimal[] devuelto = new BigDecimal[periodos.size()];
        java.util.Arrays.fill(devuelto, BigDecimal.ZERO);
        for (PagoHistorial pg : pagos) {
            if (!"VIGENTE".equals(pg.estado()) || pg.aplicadoCapital().signum() == 0 || periodos.isEmpty()) continue;
            int idx = periodos.size() - 1;
            for (int i = 0; i < periodos.size(); i++) {
                Periodo per = periodos.get(i);
                if (!pg.fechaPago().isBefore(per.fechaInicio()) && !pg.fechaPago().isAfter(per.fechaVencimiento())) {
                    idx = i;
                    break;
                }
            }
            devuelto[idx] = devuelto[idx].add(pg.aplicadoCapital());
        }
        int fila = 0;
        LocalDate ultimoVenc = null;
        BigDecimal capital = p.capitalTotal();
        BigDecimal totalInteres = BigDecimal.ZERO, totalExtra = BigDecimal.ZERO, totalPagado = BigDecimal.ZERO,
                totalDevuelto = BigDecimal.ZERO;
        for (int i = 0; i < periodos.size(); i++) {
            Periodo per = periodos.get(i);
            BigDecimal interes = BigDecimal.ZERO, extra = BigDecimal.ZERO, saldo = BigDecimal.ZERO;
            for (Cargo c : per.cargos()) {
                if (!"VIGENTE".equals(c.estado())) continue;
                if ("MENSUAL".equals(c.tipo()) || "POR_DIAS".equals(c.tipo())) interes = interes.add(c.monto());
                else extra = extra.add(c.monto());
                saldo = saldo.add(c.saldo() == null ? BigDecimal.ZERO : c.saldo());
            }
            BigDecimal pagado = interes.add(extra).subtract(saldo);
            BigDecimal alInicio = capital;
            capital = capital.subtract(devuelto[i]);
            String estado;
            Color color;
            if (interes.add(extra).signum() == 0) { estado = "Sin interés"; color = Pdf.GRIS; }
            else if (saldo.signum() == 0) { estado = "Pagado"; color = VERDE; }
            else if (per.fechaVencimiento().isBefore(hoy)) { estado = "Vencido"; color = ROJO; }
            else if (pagado.signum() > 0) { estado = "Pago parcial"; color = TINTA; }
            else { estado = "Por pagar"; color = TINTA; }
            boolean s = fila++ % 2 == 1;
            t.addCell(celda(String.valueOf(per.numero()), Element.ALIGN_CENTER, s));
            t.addCell(celda(fecha(per.fechaVencimiento()), Element.ALIGN_CENTER, s));
            t.addCell(celda(soles(alInicio), Element.ALIGN_RIGHT, s));
            t.addCell(celda(soles(interes), Element.ALIGN_RIGHT, s));
            t.addCell(celda(extra.signum() == 0 ? "—" : soles(extra), Element.ALIGN_RIGHT, s));
            t.addCell(celda(soles(pagado), Element.ALIGN_RIGHT, s));
            t.addCell(celda(devuelto[i].signum() == 0 ? "—" : soles(devuelto[i]), Element.ALIGN_RIGHT, s,
                    devuelto[i].signum() == 0 ? F_TABLA : fuente(8, Font.BOLD, VERDE)));
            t.addCell(celda(soles(capital), Element.ALIGN_RIGHT, s));
            t.addCell(celda(estado, Element.ALIGN_CENTER, s, fuente(8, Font.BOLD, color)));
            totalInteres = totalInteres.add(interes);
            totalExtra = totalExtra.add(extra);
            totalPagado = totalPagado.add(pagado);
            totalDevuelto = totalDevuelto.add(devuelto[i]);
            ultimoVenc = per.fechaVencimiento();
        }
        // Meses que vienen, sobre el capital que debe hoy
        if ("ACTIVO".equals(p.estado()) && p.capitalPendiente().signum() > 0) {
            BigDecimal cuota = p.capitalPendiente().multiply(p.tasaCliente()).setScale(2, RoundingMode.HALF_UP);
            LocalDate venc = ultimoVenc == null ? p.fechaPrimerCobro() : siguiente(ultimoVenc, p.diaCobro());
            int numero = periodos.size() + 1;
            for (int i = 0; i < MESES_PROYECTADOS; i++) {
                boolean s = fila++ % 2 == 1;
                Font f = fuente(8, Font.ITALIC, Pdf.GRIS);
                t.addCell(celda(String.valueOf(numero++), Element.ALIGN_CENTER, s, f));
                t.addCell(celda(fecha(venc), Element.ALIGN_CENTER, s, f));
                t.addCell(celda(soles(p.capitalPendiente()), Element.ALIGN_RIGHT, s, f));
                t.addCell(celda(soles(cuota), Element.ALIGN_RIGHT, s, f));
                t.addCell(celda("—", Element.ALIGN_RIGHT, s, f));
                t.addCell(celda("—", Element.ALIGN_RIGHT, s, f));
                t.addCell(celda("—", Element.ALIGN_RIGHT, s, f));
                t.addCell(celda(soles(p.capitalPendiente()), Element.ALIGN_RIGHT, s, f));
                t.addCell(celda("Proyectado", Element.ALIGN_CENTER, s, f));
                venc = siguiente(venc, p.diaCobro());
            }
        }
        if (!periodos.isEmpty()) {
            t.addCell(total("Totales", 3));
            t.addCell(totalCifra(soles(totalInteres)));
            t.addCell(totalCifra(soles(totalExtra)));
            t.addCell(totalCifra(soles(totalPagado)));
            t.addCell(totalCifra(soles(totalDevuelto)));
            t.addCell(totalCifra(""));
            t.addCell(totalCifra(""));
        }
        return t;
    }

    private static PdfPTable pagos(List<PagoHistorial> pagos) {
        PdfPTable t = tabla(new float[]{14, 16, 16, 16, 14, 24}, "Fecha", "Recibido", "A interés y mora", "A capital", "Excedente", "Estado");
        if (pagos.isEmpty()) {
            PdfPCell c = celda("Todavía no hay pagos registrados.", Element.ALIGN_CENTER, false, F_SUAVE);
            c.setColspan(6);
            t.addCell(c);
            return t;
        }
        BigDecimal recibido = BigDecimal.ZERO, interes = BigDecimal.ZERO, capital = BigDecimal.ZERO, exced = BigDecimal.ZERO;
        int fila = 0;
        for (PagoHistorial pg : pagos) {
            boolean anulado = "ANULADO".equals(pg.estado());
            boolean s = fila++ % 2 == 1;
            Font f = anulado ? fuente(8, Font.STRIKETHRU, Pdf.GRIS) : F_TABLA;
            t.addCell(celda(fecha(pg.fechaPago()), Element.ALIGN_CENTER, s, f));
            t.addCell(celda(soles(pg.montoRecibido()), Element.ALIGN_RIGHT, s, f));
            t.addCell(celda(soles(pg.aplicadoInteres()), Element.ALIGN_RIGHT, s, f));
            t.addCell(celda(soles(pg.aplicadoCapital()), Element.ALIGN_RIGHT, s, f));
            t.addCell(celda(pg.excedente().signum() == 0 ? "—" : soles(pg.excedente()), Element.ALIGN_RIGHT, s, f));
            t.addCell(celda(anulado ? "Anulado: " + texto(pg.motivoAnulacion()) : "Válido", Element.ALIGN_CENTER, s,
                    anulado ? fuente(7.5f, Font.NORMAL, ROJO) : F_TABLA));
            if (!anulado) {
                recibido = recibido.add(pg.montoRecibido());
                interes = interes.add(pg.aplicadoInteres());
                capital = capital.add(pg.aplicadoCapital());
                exced = exced.add(pg.excedente());
            }
        }
        t.addCell(total("Total", 1));
        t.addCell(totalCifra(soles(recibido)));
        t.addCell(totalCifra(soles(interes)));
        t.addCell(totalCifra(soles(capital)));
        t.addCell(totalCifra(exced.signum() == 0 ? "—" : soles(exced)));
        t.addCell(totalCifra(""));
        return t;
    }

    private static org.openpdf.text.List clausulas(PrestamoResumen p, BigDecimal factorMora) {
        String tasa = tasa(p.tasaCliente());
        List<String> c = new ArrayList<>();
        c.add("Interés. El cliente paga cada mes el " + tasa + " sobre el capital que todavía debe. El interés de cada mes "
                + "corresponde al período que empieza en la fecha de cobro anterior y se paga en la fecha de cobro.");
        c.add("El interés no se suma al capital. El capital solo baja con los abonos a capital.");
        c.add("Pagos parciales. Se aceptan. Cada pago se aplica primero a los intereses y moras más antiguos y lo que "
                + "sobra, al capital. El interés no pagado queda pendiente para el mes siguiente.");
        boolean factorUno = factorMora.compareTo(BigDecimal.ONE) == 0;
        c.add("Mora. Si un mes no se paga en su fecha, se cobra una mora diaria igual a la tasa mensual entre 30"
                + (factorUno ? "" : " multiplicada por " + factorMora.stripTrailingZeros().toPlainString())
                + " sobre el capital pendiente, desde la fecha de cobro vencida y como máximo hasta la siguiente fecha de cobro.");
        c.add("Cambio de fecha de cobro. Si el cliente pide mover su fecha de cobro, los días adicionales se cobran a la "
                + "tasa mensual entre 30 por día.");
        c.add("Devolución del capital. El capital se puede devolver en cualquier momento, total o parcialmente. "
                + "Si cancela todo antes de que se cumpla el mes, ese mes se paga solo por los días que tuvo el dinero.");
        c.add("Término. El préstamo termina cuando el capital y los intereses quedan en cero. A pedido del cliente se "
                + "entrega una constancia de cancelación.");
        org.openpdf.text.List l = new org.openpdf.text.List(org.openpdf.text.List.ORDERED);
        l.setIndentationLeft(4);
        for (String s : c) {
            int punto = s.indexOf('.');
            ListItem li = new ListItem(12f, "", F_TEXTO);
            li.add(new Chunk(s.substring(0, punto + 1), F_TEXTO_B));
            li.add(new Chunk(s.substring(punto + 1), F_TEXTO));
            li.setSpacingAfter(3);
            l.add(li);
        }
        return l;
    }

    private static PdfPTable firmas(String cliente, String dni, String prestamista) {
        PdfPTable t = new PdfPTable(new float[]{45, 10, 45});
        t.setWidthPercentage(100);
        t.setSpacingBefore(46);
        t.setKeepTogether(true);
        t.addCell(firma(cliente, dni == null || dni.isBlank() ? "Cliente" : "Cliente · DNI " + dni));
        t.addCell(vacia());
        t.addCell(firma(prestamista, "Prestamista"));
        return t;
    }

    private static PdfPCell firma(String nombre, String rol) {
        PdfPCell c = new PdfPCell();
        c.setBorder(org.openpdf.text.Rectangle.TOP);
        c.setBorderColor(TINTA);
        c.setPaddingTop(5);
        Paragraph n = new Paragraph(nombre, F_TEXTO_B);
        n.setAlignment(Element.ALIGN_CENTER);
        Paragraph r = new Paragraph(rol, F_SUAVE);
        r.setAlignment(Element.ALIGN_CENTER);
        c.addElement(n);
        c.addElement(r);
        return c;
    }

    private static PdfPCell total(String s, int colspan) {
        PdfPCell c = celda(s, Element.ALIGN_RIGHT, false, F_TABLA_B);
        c.setColspan(colspan);
        c.setBorder(org.openpdf.text.Rectangle.TOP);
        c.setBorderColor(TINTA);
        return c;
    }

    private static PdfPCell totalCifra(String s) {
        PdfPCell c = celda(s, Element.ALIGN_RIGHT, false, F_TABLA_B);
        c.setBorder(org.openpdf.text.Rectangle.TOP);
        c.setBorderColor(TINTA);
        return c;
    }

    // ------------------------------------------------------------------ ayudas

    /** Igual que fn_siguiente_vencimiento: mismo día del mes siguiente, o su último día si es más corto. */
    static LocalDate siguiente(LocalDate f, int dia) {
        LocalDate mes = f.withDayOfMonth(1).plusMonths(1);
        return mes.withDayOfMonth(Math.min(dia, mes.lengthOfMonth()));
    }

    static String nombreCliente(Cliente c) {
        String nombre = (c.nombres() + " " + (c.apellidos() == null ? "" : c.apellidos())).trim();
        return c.apodo() == null || c.apodo().isBlank() ? nombre : nombre + " («" + c.apodo() + "»)";
    }

    static String estado(String e) {
        return switch (e) {
            case "ACTIVO" -> "Activo";
            case "TERMINADO" -> "Cancelado";
            case "INCOBRABLE" -> "Incobrable";
            case "ANULADO" -> "Anulado";
            default -> e;
        };
    }

    static String numero(long id) {
        return String.format("PR-%06d", id);
    }

}
