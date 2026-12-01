package com.familia.prestamos.reporte;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * Escribe un libro .xlsx mínimo (sin librerías): varias hojas con cabecera en negrita, montos con dos
 * decimales y fechas reales de Excel. Suficiente para filtrar, sumar y hacer tablas dinámicas.
 */
final class Excel {

    record Hoja(String nombre, List<String> cabeceras, List<List<Object>> filas) {}

    private Excel() {}

    static byte[] libro(List<Hoja> hojas) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (ZipOutputStream zip = new ZipOutputStream(out, StandardCharsets.UTF_8)) {
            StringBuilder ct = new StringBuilder("""
                    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
                    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
                    <Default Extension="xml" ContentType="application/xml"/>
                    <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
                    <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
                    """);
            StringBuilder wb = new StringBuilder("""
                    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                    <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>""");
            StringBuilder rels = new StringBuilder("""
                    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">""");
            for (int i = 0; i < hojas.size(); i++) {
                int n = i + 1;
                ct.append("<Override PartName=\"/xl/worksheets/sheet").append(n)
                  .append(".xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>");
                wb.append("<sheet name=\"").append(esc(hojas.get(i).nombre())).append("\" sheetId=\"").append(n)
                  .append("\" r:id=\"rId").append(n).append("\"/>");
                rels.append("<Relationship Id=\"rId").append(n)
                    .append("\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet")
                    .append(n).append(".xml\"/>");
                poner(zip, "xl/worksheets/sheet" + n + ".xml", hoja(hojas.get(i)));
            }
            int nEstilos = hojas.size() + 1;
            rels.append("<Relationship Id=\"rId").append(nEstilos)
                .append("\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>");
            ct.append("</Types>");
            wb.append("</sheets></workbook>");
            poner(zip, "[Content_Types].xml", ct.toString());
            poner(zip, "_rels/.rels", """
                    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>""");
            poner(zip, "xl/workbook.xml", wb.toString());
            poner(zip, "xl/_rels/workbook.xml.rels", rels.toString());
            poner(zip, "xl/styles.xml", """
                    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
                    <numFmts count="2"><numFmt numFmtId="164" formatCode="#,##0.00"/><numFmt numFmtId="165" formatCode="dd/mm/yyyy"/></numFmts>
                    <fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font></fonts>
                    <fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF11212D"/></patternFill></fill></fills>
                    <borders count="1"><border/></borders>
                    <cellStyleXfs count="1"><xf/></cellStyleXfs>
                    <cellXfs count="4"><xf/><xf fontId="1" fillId="2" applyFont="1" applyFill="1"/><xf numFmtId="164" applyNumberFormat="1"/><xf numFmtId="165" applyNumberFormat="1"/></cellXfs>
                    </styleSheet>""");
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
        return out.toByteArray();
    }

    private static String hoja(Hoja h) {
        StringBuilder sb = new StringBuilder("""
                <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
                <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
                <cols>""");
        for (int c = 0; c < h.cabeceras().size(); c++) {
            sb.append("<col min=\"").append(c + 1).append("\" max=\"").append(c + 1).append("\" width=\"18\" customWidth=\"1\"/>");
        }
        sb.append("</cols><sheetData>");
        List<List<Object>> todas = new ArrayList<>();
        todas.add(new ArrayList<>(h.cabeceras()));
        todas.addAll(h.filas());
        for (int r = 0; r < todas.size(); r++) {
            sb.append("<row r=\"").append(r + 1).append("\">");
            List<Object> fila = todas.get(r);
            for (int c = 0; c < fila.size(); c++) {
                String ref = columna(c) + (r + 1);
                Object v = fila.get(c);
                if (r == 0) {
                    sb.append("<c r=\"").append(ref).append("\" t=\"inlineStr\" s=\"1\"><is><t>").append(esc(String.valueOf(v))).append("</t></is></c>");
                } else if (v == null) {
                    sb.append("<c r=\"").append(ref).append("\"/>");
                } else if (v instanceof BigDecimal b) {
                    sb.append("<c r=\"").append(ref).append("\" s=\"2\"><v>").append(b.toPlainString()).append("</v></c>");
                } else if (v instanceof Number n) {
                    sb.append("<c r=\"").append(ref).append("\"><v>").append(n).append("</v></c>");
                } else if (v instanceof LocalDate d) {
                    long serial = ChronoUnit.DAYS.between(LocalDate.of(1899, 12, 30), d);
                    sb.append("<c r=\"").append(ref).append("\" s=\"3\"><v>").append(serial).append("</v></c>");
                } else {
                    sb.append("<c r=\"").append(ref).append("\" t=\"inlineStr\"><is><t>").append(esc(String.valueOf(v))).append("</t></is></c>");
                }
            }
            sb.append("</row>");
        }
        sb.append("</sheetData>");
        if (!h.cabeceras().isEmpty()) {
            sb.append("<autoFilter ref=\"A1:").append(columna(h.cabeceras().size() - 1)).append(Math.max(1, todas.size())).append("\"/>");
        }
        sb.append("</worksheet>");
        return sb.toString();
    }

    private static String columna(int i) {
        StringBuilder s = new StringBuilder();
        i++;
        while (i > 0) {
            int m = (i - 1) % 26;
            s.insert(0, (char) ('A' + m));
            i = (i - 1) / 26;
        }
        return s.toString();
    }

    private static void poner(ZipOutputStream zip, String nombre, String contenido) throws IOException {
        zip.putNextEntry(new ZipEntry(nombre));
        zip.write(contenido.strip().getBytes(StandardCharsets.UTF_8));
        zip.closeEntry();
    }

    private static String esc(String s) {
        StringBuilder b = new StringBuilder(s.length());
        for (char ch : s.toCharArray()) {
            switch (ch) {
                case '&' -> b.append("&amp;");
                case '<' -> b.append("&lt;");
                case '>' -> b.append("&gt;");
                case '"' -> b.append("&quot;");
                default -> { if (ch >= 0x20 || ch == '\t' || ch == '\n') b.append(ch); }
            }
        }
        return b.toString();
    }
}
