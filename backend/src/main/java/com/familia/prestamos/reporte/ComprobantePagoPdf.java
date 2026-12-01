package com.familia.prestamos.reporte;

import com.familia.prestamos.cliente.ClienteDtos.Cliente;
import com.familia.prestamos.prestamo.PrestamoDtos.PagoHistorial;
import com.familia.prestamos.prestamo.PrestamoDtos.PrestamoResumen;
import org.openpdf.text.Document;
import org.openpdf.text.DocumentException;
import org.openpdf.text.Element;
import org.openpdf.text.Paragraph;
import org.openpdf.text.pdf.PdfPCell;
import org.openpdf.text.pdf.PdfPTable;

import java.awt.Color;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;

import static com.familia.prestamos.reporte.Pdf.*;

/** Comprobante de un pago para entregar al cliente: cuánto pagó, a qué se aplicó y cuánto capital le queda. */
final class ComprobantePagoPdf {

    /** Saldos del préstamo justo después de este pago. */
    record Despues(BigDecimal capitalPendiente, BigDecimal capitalDevueltoTotal, BigDecimal interesPagadoTotal) {}

    private ComprobantePagoPdf() {}

    static String numero(long idPago) {
        return String.format("CP-%06d", idPago);
    }

    static byte[] generar(Pdf.Encabezado enc, PagoHistorial pg, PrestamoResumen p, Cliente cliente,
                          String prestamista, Despues despues, boolean esUltimo) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        Document doc = Pdf.abrir(out, enc);
        boolean anulado = "ANULADO".equals(pg.estado());
        try {
            doc.add(titulo("Comprobante de pago"));
            doc.add(subtitulo(numero(pg.idPago()) + " · Préstamo " + HojaPrestamoPdf.numero(p.idPrestamo())
                    + " · " + fechaLarga(pg.fechaPago())));

            if (anulado) {
                Paragraph a = new Paragraph("PAGO ANULADO: " + texto(pg.motivoAnulacion())
                        + ". Este comprobante no tiene validez.", fuente(10, org.openpdf.text.Font.BOLD, ROJO));
                a.setSpacingAfter(6);
                doc.add(a);
            }

            doc.add(seccion("Datos"));
            doc.add(datos(3,
                    "Cliente", HojaPrestamoPdf.nombreCliente(cliente),
                    "DNI", texto(cliente.dni()),
                    "Prestamista", prestamista,
                    "Fecha del pago", fecha(pg.fechaPago()),
                    "Préstamo", soles(p.capitalTotal()) + " al " + tasa(p.tasaCliente()) + " mensual",
                    "Registrado", fechaHora(pg.fechaRegistro()) + " por " + pg.registradoPor()));

            doc.add(seccion("Detalle del pago"));
            PdfPTable t = tabla(new float[]{70, 30}, "Concepto", "Monto");
            fila(t, "Interés y mora", pg.aplicadoInteres(), false);
            fila(t, "Devolución de capital", pg.aplicadoCapital(), true);
            if (pg.excedente().signum() > 0) fila(t, "Excedente (a favor del cliente)", pg.excedente(), false);
            PdfPCell tc = celda("Total recibido", Element.ALIGN_RIGHT, false, F_TABLA_B);
            tc.setBorder(org.openpdf.text.Rectangle.TOP);
            tc.setBorderColor(TINTA);
            t.addCell(tc);
            PdfPCell tv = celda(soles(pg.montoRecibido()), Element.ALIGN_RIGHT, false, fuente(10, org.openpdf.text.Font.BOLD, TINTA));
            tv.setBorder(org.openpdf.text.Rectangle.TOP);
            tv.setBorderColor(TINTA);
            t.addCell(tv);
            doc.add(t);

            doc.add(seccion("Cómo queda el préstamo después de este pago"));
            doc.add(cifras(
                    new String[]{"Capital que debe", "Capital devuelto en total", "Interés pagado en total"},
                    new String[]{soles(despues.capitalPendiente()), soles(despues.capitalDevueltoTotal()),
                            soles(despues.interesPagadoTotal())},
                    new Color[]{null, despues.capitalDevueltoTotal().signum() > 0 ? VERDE : null, null}));
            if (!anulado && esUltimo) {
                String prox = "TERMINADO".equals(p.estado())
                        ? "Con este pago el préstamo quedó cancelado."
                        : p.fechaProximoCobro() == null ? ""
                        : "Próxima fecha de cobro: " + fecha(p.fechaProximoCobro()) + ". Interés pendiente hoy: "
                          + soles(p.interesPendiente()) + ".";
                if (!prox.isEmpty()) doc.add(nota(prox));
            }

            PdfPTable f = new PdfPTable(new float[]{50, 50});
            f.setWidthPercentage(60);
            f.setHorizontalAlignment(Element.ALIGN_RIGHT);
            f.setSpacingBefore(50);
            PdfPCell c = new PdfPCell();
            c.setColspan(2);
            c.setBorder(org.openpdf.text.Rectangle.TOP);
            c.setBorderColor(TINTA);
            c.setPaddingTop(5);
            Paragraph n = new Paragraph(prestamista, F_TEXTO_B);
            n.setAlignment(Element.ALIGN_CENTER);
            Paragraph r = new Paragraph("Recibí conforme · Prestamista", F_SUAVE);
            r.setAlignment(Element.ALIGN_CENTER);
            c.addElement(n);
            c.addElement(r);
            f.addCell(c);
            doc.add(f);
        } catch (DocumentException e) {
            throw new IllegalStateException("No se pudo generar el comprobante", e);
        } finally {
            doc.close();
        }
        return out.toByteArray();
    }

    private static void fila(PdfPTable t, String concepto, BigDecimal monto, boolean sombreada) {
        t.addCell(celda(concepto, Element.ALIGN_LEFT, sombreada));
        t.addCell(celda(soles(monto), Element.ALIGN_RIGHT, sombreada));
    }
}
