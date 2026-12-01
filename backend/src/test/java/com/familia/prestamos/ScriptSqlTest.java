package com.familia.prestamos;

import org.junit.jupiter.api.Test;

import java.nio.file.Files;
import java.nio.file.Path;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ScriptSqlTest {

    @Test
    void separaElScriptComoElClienteMysql() throws Exception {
        Path script = PrestamosIntegracionTest.ubicarScript();
        if (script == null) return;  // sin la carpeta database_v2 al lado no hay nada que probar
        var sentencias = ScriptSql.sentencias(Files.readString(script));
        long procedimientos = sentencias.stream().filter(s -> s.startsWith("CREATE PROCEDURE")).count();
        long triggers = sentencias.stream().filter(s -> s.startsWith("CREATE TRIGGER")).count();
        long funciones = sentencias.stream().filter(s -> s.startsWith("CREATE FUNCTION")).count();
        assertEquals(13, procedimientos);
        assertEquals(26, triggers);
        assertEquals(14, funciones);   // v2.1: fn_mora_hasta
        assertTrue(sentencias.stream().noneMatch(s -> s.endsWith("$$")));
    }
}
