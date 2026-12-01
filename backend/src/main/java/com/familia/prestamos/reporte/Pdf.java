package com.familia.prestamos.reporte;

import org.openpdf.text.*;
import org.openpdf.text.pdf.*;

import java.awt.Color;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.text.DecimalFormat;
import java.text.DecimalFormatSymbols;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.Locale;

/**
 * Estilo común de los documentos: encabezado con el nombre del negocio, títulos, tablas y pie con
 * número de documento y "Página X de Y". Usa la paleta de la app (tinta #06141B, gris #4A5C6A).
 */
final class Pdf {

    static final Color TINTA = new Color(0x06, 0x14, 0x1B);
    static final Color OSCURO = new Color(0x11, 0x21, 0x2D);
    static final Color GRIS = new Color(0x4A, 0x5C, 0x6A);
    static final Color BORDE = new Color(0x9B, 0xA8, 0xAB);
    static final Color FONDO = new Color(0xF3, 0xF5, 0xF5);
    static final Color FONDO2 = new Color(0xE4, 0xE8, 0xE8);
    static final Color ROJO = new Color(0xA8, 0x47, 0x3A);
    static final Color VERDE = new Color(0x3B, 0x6E, 0x57);

    static final Font F_MARCA = fuente(15, Font.BOLD, Color.WHITE);
    static final Font F_MARCA_SUB = fuente(8, Font.NORMAL, new Color(0xCC, 0xD6, 0xD8));
    static final Font F_TITULO = fuente(16, Font.BOLD, TINTA);
    static final Font F_SECCION = fuente(10.5f, Font.BOLD, TINTA);
    static final Font F_TEXTO = fuente(9, Font.NORMAL, TINTA);
    static final Font F_TEXTO_B = fuente(9, Font.BOLD, TINTA);
    static final Font F_SUAVE = fuente(8, Font.NORMAL, GRIS);
    static final Font F_ETIQUETA = fuente(7.5f, Font.NORMAL, GRIS);
    static final Font F_CIFRA = fuente(13, Font.BOLD, TINTA);
    static final Font F_TABLA_CAB = fuente(7.5f, Font.BOLD, Color.WHITE);
    static final Font F_TABLA = fuente(8, Font.NORMAL, TINTA);
    static final Font F_TABLA_B = fuente(8, Font.BOLD, TINTA);

    private static final Locale PE = Locale.of("es", "PE");
    private static final DateTimeFormatter FECHA = DateTimeFormatter.ofPattern("dd/MM/yyyy");
    private static final DateTimeFormatter FECHA_LARGA = DateTimeFormatter.ofPattern("d 'de' MMMM 'de' yyyy", PE);
    private static final DateTimeFormatter FECHA_HORA = DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm");

    private Pdf() {}

    static Font fuente(float tam, int estilo, Color color) {
        return new Font(Font.HELVETICA, tam, estilo, color);
    }

    // ------------------------------------------------------------------ formatos

    static String soles(BigDecimal v) {
        DecimalFormat f = new DecimalFormat("#,##0.00", DecimalFormatSymbols.getInstance(Locale.US));
        return "S/ " + f.format(v == null ? BigDecimal.ZERO : v.setScale(2, RoundingMode.HALF_UP));
    }

    static String tasa(BigDecimal t) {
        if (t == null) return "—";
        return t.multiply(BigDecimal.valueOf(100)).stripTrailingZeros().toPlainString() + " %";
    }

    static String fecha(LocalDate d) {
        return d == null ? "—" : d.format(FECHA);
    }

    static String fechaLarga(LocalDate d) {
        return d == null ? "—" : d.format(FECHA_LARGA);
    }

    static String fechaHora(LocalDateTime d) {
        return d == null ? "—" : d.format(FECHA_HORA);
    }

    static String texto(String s) {
        return s == null || s.isBlank() ? "—" : s;
    }

    // ------------------------------------------------------------------ documento

    record Encabezado(String negocio, String documento, String telefono, String direccion,
                      String tituloDoc, String numeroDoc, LocalDateTime emitido) {}

    /** Crea el documento A4 con el pie de página numerado. */
    static Document abrir(ByteArrayOutputStream out, Encabezado e) {
        Document doc = new Document(PageSize.A4, 40, 40, 40, 52);
        PdfWriter w = PdfWriter.getInstance(doc, out);
        w.setPageEvent(new Pie(e));
        doc.addTitle(e.tituloDoc() + " " + e.numeroDoc());
        doc.addAuthor(e.negocio());
        doc.addCreator("Sistema de Préstamos");
        doc.open();
        doc.add(banda(e));
        return doc;
    }

    /** Banda oscura con el nombre del negocio a la izquierda y el tipo y número de documento a la derecha. */
    private static PdfPTable banda(Encabezado e) {
        PdfPTable t = new PdfPTable(new float[]{60, 40});
        t.setWidthPercentage(100);
        PdfPCell izq = new PdfPCell();
        izq.addElement(new Paragraph(e.negocio(), F_MARCA));
        StringBuilder sub = new StringBuilder();
        agregar(sub, e.documento() == null || e.documento().isBlank() ? null : "RUC/DNI " + e.documento());
        agregar(sub, e.telefono() == null || e.telefono().isBlank() ? null : "Tel. " + e.telefono());
        agregar(sub, e.direccion());
        if (!sub.isEmpty()) izq.addElement(new Paragraph(sub.toString(), F_MARCA_SUB));
        estiloBanda(izq);
        PdfPCell der = new PdfPCell();
        Paragraph tipo = new Paragraph(e.tituloDoc().toUpperCase(), fuente(8.5f, Font.BOLD, Color.WHITE));
        tipo.setAlignment(Element.ALIGN_RIGHT);
        Paragraph num = new Paragraph("N.º " + e.numeroDoc(), fuente(12, Font.BOLD, Color.WHITE));
        num.setAlignment(Element.ALIGN_RIGHT);
        Paragraph fec = new Paragraph("Emitido el " + fechaHora(e.emitido()), F_MARCA_SUB);
        fec.setAlignment(Element.ALIGN_RIGHT);
        der.addElement(tipo);
        der.addElement(num);
        der.addElement(fec);
        estiloBanda(der);
        t.addCell(izq);
        t.addCell(der);
        t.setSpacingAfter(14);
        return t;
    }

    private static void agregar(StringBuilder sb, String s) {
        if (s == null || s.isBlank()) return;
        if (!sb.isEmpty()) sb.append("  ·  ");
        sb.append(s);
    }

    private static void estiloBanda(PdfPCell c) {
        c.setBackgroundColor(OSCURO);
        c.setBorder(Rectangle.NO_BORDER);
        c.setPadding(12);
        c.setPaddingTop(8);
        c.setVerticalAlignment(Element.ALIGN_MIDDLE);
    }

    static Paragraph titulo(String s) {
        Paragraph p = new Paragraph(s, F_TITULO);
        p.setSpacingAfter(2);
        return p;
    }

    static Paragraph subtitulo(String s) {
        Paragraph p = new Paragraph(s, F_SUAVE);
        p.setSpacingAfter(10);
        return p;
    }

    /** Título de sección con una línea fina debajo. */
    static PdfPTable seccion(String s) {
        PdfPTable t = new PdfPTable(1);
        t.setWidthPercentage(100);
        PdfPCell c = new PdfPCell(new Phrase(s.toUpperCase(), F_SECCION));
        c.setBorder(Rectangle.BOTTOM);
        c.setBorderColor(TINTA);
        c.setBorderWidth(1.2f);
        c.setPaddingBottom(4);
        c.setPaddingLeft(0);
        t.addCell(c);
        t.setSpacingBefore(12);
        t.setSpacingAfter(6);
        return t;
    }

    /** Cuadrícula de pares etiqueta / valor (n columnas de pares). */
    static PdfPTable datos(int columnas, String... pares) {
        PdfPTable t = new PdfPTable(columnas);
        t.setWidthPercentage(100);
        for (int i = 0; i + 1 < pares.length; i += 2) {
            PdfPCell c = new PdfPCell();
            c.setBorder(Rectangle.NO_BORDER);
            c.setPadding(3);
            c.setPaddingBottom(6);
            c.addElement(new Paragraph(pares[i], F_ETIQUETA));
            c.addElement(new Paragraph(pares[i + 1], F_TEXTO_B));
            t.addCell(c);
        }
        int resto = (pares.length / 2) % columnas;
        if (resto != 0) for (int i = resto; i < columnas; i++) t.addCell(vacia());
        return t;
    }

    /** Fila de recuadros con cifras grandes (resumen). */
    static PdfPTable cifras(String[] etiquetas, String[] valores, Color[] colores) {
        PdfPTable t = new PdfPTable(etiquetas.length);
        t.setWidthPercentage(100);
        for (int i = 0; i < etiquetas.length; i++) {
            PdfPCell c = new PdfPCell();
            c.setBackgroundColor(i == etiquetas.length - 1 ? FONDO2 : FONDO);
            c.setBorderColor(Color.WHITE);
            c.setBorderWidth(2);
            c.setPadding(8);
            c.addElement(new Paragraph(etiquetas[i], F_ETIQUETA));
            Color col = colores != null && colores[i] != null ? colores[i] : TINTA;
            c.addElement(new Paragraph(valores[i], fuente(12.5f, Font.BOLD, col)));
            t.addCell(c);
        }
        return t;
    }

    static PdfPTable tabla(float[] anchos, String... cabeceras) {
        PdfPTable t = new PdfPTable(anchos);
        t.setWidthPercentage(100);
        t.setHeaderRows(1);
        for (String h : cabeceras) {
            PdfPCell c = new PdfPCell(new Phrase(h, F_TABLA_CAB));
            c.setBackgroundColor(OSCURO);
            c.setBorderColor(OSCURO);
            c.setPadding(5);
            c.setHorizontalAlignment(h.startsWith(" ") ? Element.ALIGN_LEFT : Element.ALIGN_CENTER);
            t.addCell(c);
        }
        return t;
    }

    static PdfPCell celda(String s, int alineacion, boolean sombreada) {
        return celda(s, alineacion, sombreada, F_TABLA);
    }

    static PdfPCell celda(String s, int alineacion, boolean sombreada, Font f) {
        PdfPCell c = new PdfPCell(new Phrase(s, f));
        c.setHorizontalAlignment(alineacion);
        c.setPadding(4.5f);
        c.setBorder(Rectangle.BOTTOM);
        c.setBorderColor(FONDO2);
        if (sombreada) c.setBackgroundColor(FONDO);
        return c;
    }

    static PdfPCell vacia() {
        PdfPCell c = new PdfPCell(new Phrase(""));
        c.setBorder(Rectangle.NO_BORDER);
        return c;
    }

    static Paragraph nota(String s) {
        Paragraph p = new Paragraph(s, F_SUAVE);
        p.setSpacingBefore(4);
        return p;
    }

    /** Pie: número de documento a la izquierda y "Página X de Y" a la derecha. */
    private static final class Pie extends PdfPageEventHelper {
        private final Encabezado e;
        private PdfTemplate total;
        private BaseFont base;

        Pie(Encabezado e) {
            this.e = e;
        }

        @Override
        public void onOpenDocument(PdfWriter w, Document d) {
            total = w.getDirectContent().createTemplate(30, 12);
            try {
                base = BaseFont.createFont(BaseFont.HELVETICA, BaseFont.WINANSI, BaseFont.NOT_EMBEDDED);
            } catch (Exception ex) {
                throw new IllegalStateException(ex);
            }
        }

        @Override
        public void onEndPage(PdfWriter w, Document d) {
            PdfContentByte cb = w.getDirectContent();
            float y = 28;
            cb.setColorStroke(BORDE);
            cb.setLineWidth(0.5f);
            cb.moveTo(d.left(), y + 10);
            cb.lineTo(d.right(), y + 10);
            cb.stroke();
            cb.beginText();
            cb.setFontAndSize(base, 7);
            cb.setColorFill(GRIS);
            cb.showTextAligned(Element.ALIGN_LEFT, e.negocio() + "  ·  " + e.tituloDoc() + " N.º " + e.numeroDoc()
                    + "  ·  Generado por el Sistema de Préstamos", d.left(), y, 0);
            String pag = "Página " + w.getPageNumber() + " de ";
            float ancho = base.getWidthPoint(pag, 7);
            cb.showTextAligned(Element.ALIGN_LEFT, pag, d.right() - ancho - 14, y, 0);
            cb.endText();
            cb.addTemplate(total, d.right() - 14, y);
        }

        @Override
        public void onCloseDocument(PdfWriter w, Document d) {
            total.beginText();
            total.setFontAndSize(base, 7);
            total.setColorFill(GRIS);
            total.showText(String.valueOf(Math.max(1, w.getPageNumber() - 1)));
            total.endText();
        }
    }
}
