package com.familia.prestamos.reporte;

import com.familia.prestamos.dashboard.DashboardController.DashboardUsuario;
import com.familia.prestamos.obligacion.ObligacionController.CuentaFamiliar;
import com.familia.prestamos.prestamo.PrestamoDtos.PrestamoResumen;
import org.openpdf.text.*;
import org.openpdf.text.pdf.PdfPCell;
import org.openpdf.text.pdf.PdfPTable;

import java.awt.Color;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.time.YearMonth;
import java.time.format.DateTimeFormatter;
import java.util.List;
import java.util.Locale;

import static com.familia.prestamos.reporte.Pdf.*;

/** Reporte de cartera de un familiar (o de toda la familia para el administrador) con los cobros de un mes. */
final class CarteraPdf {

    record CobroMes(LocalDate fecha, long idPrestamo, String cliente, String titular, BigDecimal recibido,
                    BigDecimal interes, BigDecimal capital) {}

    private CarteraPdf() {}

    static byte[] generar(Pdf.Encabezado enc, String paraQuien, YearMonth mes, LocalDate hoy,
                          DashboardUsuario dash, List<PrestamoResumen> prestamos, List<CobroMes> cobros,
                          List<CuentaFamiliar> cuentas) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        Document doc = Pdf.abrir(out, enc);
        String nombreMes = mes.format(DateTimeFormatter.ofPattern("MMMM 'de' yyyy", Locale.of("es", "PE")));
        try {
            doc.add(titulo("Reporte de cartera"));
            doc.add(subtitulo(paraQuien + " · Cobros de " + nombreMes + " · Situación al " + fechaLarga(hoy)));

            List<PrestamoResumen> activos = prestamos.stream().filter(p -> "ACTIVO".equals(p.estado())).toList();
            BigDecimal capital = suma(activos.stream().map(PrestamoResumen::capitalPendiente).toList());
            BigDecimal porCobrar = suma(activos.stream().map(PrestamoResumen::totalParaPonerseAlDia).toList());
            long atrasados = activos.stream().filter(p -> p.diasAtraso() > 0).count();
            BigDecimal cobradoMes = suma(cobros.stream().map(CobroMes::recibido).toList());

            doc.add(seccion("Resumen"));
            doc.add(cifras(
                    new String[]{"Préstamos activos", "Capital en la calle", "Por cobrar a hoy", "Atrasados", "Cobrado en el mes"},
                    new String[]{String.valueOf(activos.size()), soles(capital), soles(porCobrar), String.valueOf(atrasados),
                            soles(cobradoMes)},
                    new Color[]{null, null, null, atrasados > 0 ? ROJO : VERDE, null}));
            if (dash != null) {
                doc.add(new Paragraph(" ", F_SUAVE));
                doc.add(datos(4,
                        "Capital propio en la calle", soles(dash.capitalPropioEnCalle()),
                        "Capital en préstamos de otros", soles(dash.capitalEnPrestamosDeOtros()),
                        "Interés cobrado a clientes", soles(dash.interesCobradoAClientes()),
                        "Interés pagado a socios", soles(dash.interesQuePagaASocios()),
                        "Interés ganado como socio", soles(dash.interesGanadoComoSocio()),
                        "Ganancia neta acumulada", soles(dash.gananciaNeta()),
                        "Le deben familiares", soles(dash.porCobrarAFamilia()),
                        "Debe a familiares", soles(dash.porPagarAFamilia())));
            }

            // Cobros del mes
            doc.add(seccion("Cobros de " + nombreMes));
            PdfPTable tc = tabla(new float[]{12, 12, 30, 10, 12, 12, 12}, "Fecha", "Préstamo", " Cliente", "Titular",
                    "Recibido", "A interés", "A capital");
            if (cobros.isEmpty()) {
                PdfPCell c = celda("No hubo cobros en este mes.", Element.ALIGN_CENTER, false, F_SUAVE);
                c.setColspan(7);
                tc.addCell(c);
            } else {
                int fila = 0;
                for (CobroMes c : cobros) {
                    boolean s = fila++ % 2 == 1;
                    tc.addCell(celda(fecha(c.fecha()), Element.ALIGN_CENTER, s));
                    tc.addCell(celda(HojaPrestamoPdf.numero(c.idPrestamo()), Element.ALIGN_CENTER, s));
                    tc.addCell(celda(c.cliente(), Element.ALIGN_LEFT, s));
                    tc.addCell(celda(c.titular(), Element.ALIGN_CENTER, s));
                    tc.addCell(celda(soles(c.recibido()), Element.ALIGN_RIGHT, s));
                    tc.addCell(celda(soles(c.interes()), Element.ALIGN_RIGHT, s));
                    tc.addCell(celda(soles(c.capital()), Element.ALIGN_RIGHT, s));
                }
                tc.addCell(totalFila("Total del mes", 4));
                tc.addCell(totalFila(soles(cobradoMes), 1));
                tc.addCell(totalFila(soles(suma(cobros.stream().map(CobroMes::interes).toList())), 1));
                tc.addCell(totalFila(soles(suma(cobros.stream().map(CobroMes::capital).toList())), 1));
            }
            doc.add(tc);

            // Cartera activa
            doc.add(seccion("Préstamos activos"));
            PdfPTable tp = tabla(new float[]{11, 27, 8, 13, 8, 12, 9, 12}, "Préstamo", " Cliente", "Titular",
                    "Capital pend.", "Tasa", "Próx. cobro", "Atraso", "Para ponerse al día");
            if (activos.isEmpty()) {
                PdfPCell c = celda("No hay préstamos activos.", Element.ALIGN_CENTER, false, F_SUAVE);
                c.setColspan(8);
                tp.addCell(c);
            } else {
                int fila = 0;
                for (PrestamoResumen p : activos) {
                    boolean s = fila++ % 2 == 1;
                    boolean tarde = p.diasAtraso() > 0;
                    tp.addCell(celda(HojaPrestamoPdf.numero(p.idPrestamo()), Element.ALIGN_CENTER, s));
                    tp.addCell(celda(p.cliente(), Element.ALIGN_LEFT, s));
                    tp.addCell(celda(p.titularCodigo(), Element.ALIGN_CENTER, s));
                    tp.addCell(celda(soles(p.capitalPendiente()), Element.ALIGN_RIGHT, s));
                    tp.addCell(celda(tasa(p.tasaCliente()), Element.ALIGN_CENTER, s));
                    tp.addCell(celda(fecha(p.fechaProximoCobro()), Element.ALIGN_CENTER, s));
                    tp.addCell(celda(tarde ? p.diasAtraso() + " d" : "Al día", Element.ALIGN_CENTER, s,
                            fuente(8, Font.BOLD, tarde ? ROJO : VERDE)));
                    tp.addCell(celda(soles(p.totalParaPonerseAlDia()), Element.ALIGN_RIGHT, s));
                }
                tp.addCell(totalFila("Total", 3));
                tp.addCell(totalFila(soles(capital), 1));
                tp.addCell(totalFila("", 3));
                tp.addCell(totalFila(soles(porCobrar), 1));
            }
            doc.add(tp);

            // Cuentas entre familiares
            doc.add(seccion("Cuentas pendientes entre familiares"));
            PdfPTable tf = tabla(new float[]{20, 20, 15, 15, 15, 15}, "Debe", "A", "Interés", "Capital", "Total", "Desde");
            if (cuentas.isEmpty()) {
                PdfPCell c = celda("No hay deudas pendientes entre familiares.", Element.ALIGN_CENTER, false, F_SUAVE);
                c.setColspan(6);
                tf.addCell(c);
            } else {
                int fila = 0;
                for (CuentaFamiliar c : cuentas) {
                    boolean s = fila++ % 2 == 1;
                    tf.addCell(celda(c.deudorCodigo(), Element.ALIGN_CENTER, s));
                    tf.addCell(celda(c.acreedorCodigo(), Element.ALIGN_CENTER, s));
                    tf.addCell(celda(soles(c.interesPendiente()), Element.ALIGN_RIGHT, s));
                    tf.addCell(celda(soles(c.capitalPendiente()), Element.ALIGN_RIGHT, s));
                    tf.addCell(celda(soles(c.totalPendiente()), Element.ALIGN_RIGHT, s, F_TABLA_B));
                    tf.addCell(celda(fecha(c.deudaMasAntigua()), Element.ALIGN_CENTER, s));
                }
            }
            doc.add(tf);
            doc.add(nota("Montos calculados por el sistema a la fecha de emisión. La mora incluida en \"Para ponerse al día\" "
                    + "es la que se cobraría si el cliente pagara hoy."));
        } catch (DocumentException e) {
            throw new IllegalStateException("No se pudo generar el PDF", e);
        } finally {
            doc.close();
        }
        return out.toByteArray();
    }

    private static BigDecimal suma(List<BigDecimal> v) {
        return v.stream().filter(java.util.Objects::nonNull).reduce(BigDecimal.ZERO, BigDecimal::add);
    }

    private static PdfPCell totalFila(String s, int colspan) {
        PdfPCell c = celda(s, Element.ALIGN_RIGHT, false, F_TABLA_B);
        c.setColspan(colspan);
        c.setBorder(org.openpdf.text.Rectangle.TOP);
        c.setBorderColor(TINTA);
        return c;
    }
}
