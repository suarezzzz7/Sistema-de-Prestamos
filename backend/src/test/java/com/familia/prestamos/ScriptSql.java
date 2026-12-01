package com.familia.prestamos;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.Statement;
import java.util.ArrayList;
import java.util.List;

/** Ejecuta un script .sql con DELIMITER (como el cliente mysql) por JDBC. Solo para pruebas. */
final class ScriptSql {
    private ScriptSql() {}

    static List<String> sentencias(String script) {
        List<String> out = new ArrayList<>();
        String delim = ";";
        StringBuilder actual = new StringBuilder();
        for (String linea : script.split("\\R")) {
            String t = linea.trim();
            if (actual.isEmpty() && (t.isEmpty() || t.startsWith("--"))) continue;
            if (t.toUpperCase().startsWith("DELIMITER ")) {
                delim = t.substring(10).trim();
                continue;
            }
            String sinComentario = quitarComentario(linea).stripTrailing();
            if (sinComentario.endsWith(delim)) {
                actual.append(sinComentario, 0, sinComentario.length() - delim.length());
                out.add(actual.toString().trim());
                actual.setLength(0);
            } else {
                actual.append(linea).append('\n');
            }
        }
        if (!actual.toString().isBlank()) out.add(actual.toString().trim());
        return out;
    }

    /** Quita un comentario "-- ..." al final de la línea (fuera de comillas). */
    private static String quitarComentario(String s) {
        boolean comilla = false;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '\'') comilla = !comilla;
            if (!comilla && c == '-' && i + 1 < s.length() && s.charAt(i + 1) == '-'
                    && (i + 2 >= s.length() || Character.isWhitespace(s.charAt(i + 2)))) {
                return s.substring(0, i);
            }
        }
        return s;
    }

    static void ejecutar(Connection con, Path archivo, String baseOriginal, String baseNueva) throws Exception {
        String script = Files.readString(archivo, StandardCharsets.UTF_8).replace(baseOriginal, baseNueva);
        try (Statement st = con.createStatement()) {
            st.execute("SET @confirmar_borrado = 1");   // la base de pruebas se recrea siempre
            for (String s : sentencias(script)) {
                st.execute(s);
            }
        }
    }
}
