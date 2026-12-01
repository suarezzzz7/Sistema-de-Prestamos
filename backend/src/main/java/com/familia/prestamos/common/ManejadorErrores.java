package com.familia.prestamos.common;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.security.authorization.AuthorizationDeniedException;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;

import java.sql.SQLException;
import java.time.OffsetDateTime;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Traduce las excepciones a respuestas JSON. Los SIGNAL SQLSTATE '45000' de los triggers y
 * procedimientos llegan con su mensaje tal cual (ya están escritos para el usuario).
 */
@RestControllerAdvice
public class ManejadorErrores {

    private static final Logger log = LoggerFactory.getLogger(ManejadorErrores.class);
    private static final Pattern CONSTRAINT = Pattern.compile("(?i)constraint [`']?(\\w+)[`']?");
    private static final Pattern DUPLICADO = Pattern.compile("(?i)duplicate entry .* for key [`']?(\\w+)[`']?");

    /** Mensajes de los CHECK y UNIQUE de la base, por nombre de restricción. */
    private static final Map<String, String> RESTRICCIONES = Map.ofEntries(
            Map.entry("chk_usuario_tasa", "La tasa debe estar entre 0 y 1 (por ejemplo 0.15 = 15 %)."),
            Map.entry("chk_usuario_color", "El color debe tener el formato #RRGGBB."),
            Map.entry("chk_cliente_dni", "El DNI debe tener 8 dígitos."),
            Map.entry("chk_prestamo_capital", "El capital debe ser mayor que cero."),
            Map.entry("chk_prestamo_tasa", "La tasa del cliente debe estar entre 0 y 1 (por ejemplo 0.15 = 15 %)."),
            Map.entry("chk_prestamo_fechas", "La fecha del primer cobro debe ser posterior a la fecha de desembolso."),
            Map.entry("chk_prestamo_dia", "El día de cobro debe estar entre 1 y 31."),
            Map.entry("chk_fondeo_capital", "El aporte del socio debe ser mayor que cero."),
            Map.entry("chk_fondeo_tasa", "La tasa del socio debe estar entre 0 y 1."),
            Map.entry("uq_cliente_dni", "Ya existe un cliente con ese DNI."),
            Map.entry("uq_usuario_email", "Ya existe un usuario con ese correo."),
            Map.entry("uq_usuario_codigo", "Ya existe un usuario con ese código."),
            Map.entry("uq_fondeo_prestamo_socio", "Ese familiar ya figura como socio del préstamo."),
            Map.entry("uq_cargo_mensual", "El interés de ese mes ya estaba generado."),
            Map.entry("uq_periodo_numero", "Ese mes del préstamo ya estaba generado."),
            Map.entry("uq_obligacion_interes", "La deuda de interés de ese mes ya estaba generada."));

    @ExceptionHandler(NoEncontradoException.class)
    ResponseEntity<ApiError> noEncontrado(NoEncontradoException e) {
        return respuesta(HttpStatus.NOT_FOUND, e.getMessage());
    }

    @ExceptionHandler(ProhibidoException.class)
    ResponseEntity<ApiError> prohibido(ProhibidoException e) {
        return respuesta(HttpStatus.FORBIDDEN, e.getMessage());
    }

    @ExceptionHandler({AccessDeniedException.class, AuthorizationDeniedException.class})
    ResponseEntity<ApiError> accesoDenegado(RuntimeException e) {
        return respuesta(HttpStatus.FORBIDDEN, "No tiene permiso para esta operación.");
    }

    @ExceptionHandler(ConflictoException.class)
    ResponseEntity<ApiError> conflicto(ConflictoException e) {
        return ResponseEntity.status(HttpStatus.CONFLICT)
                .body(ApiError.conCodigo(409, HttpStatus.CONFLICT.getReasonPhrase(), e.getMessage(), e.codigo()));
    }

    @ExceptionHandler(ReglaNegocioException.class)
    ResponseEntity<ApiError> regla(ReglaNegocioException e) {
        return respuesta(HttpStatus.UNPROCESSABLE_CONTENT, e.getMessage());
    }

    @ExceptionHandler(MethodArgumentNotValidException.class)
    ResponseEntity<ApiError> validacion(MethodArgumentNotValidException e) {
        Map<String, String> campos = new LinkedHashMap<>();
        e.getBindingResult().getFieldErrors().forEach(f -> campos.putIfAbsent(f.getField(), f.getDefaultMessage()));
        ApiError error = new ApiError(400, "Datos inválidos", "Revise los datos enviados.", campos, OffsetDateTime.now(), null);
        return ResponseEntity.badRequest().body(error);
    }

    @ExceptionHandler({HttpMessageNotReadableException.class, MethodArgumentTypeMismatchException.class})
    ResponseEntity<ApiError> mal(Exception e) {
        return respuesta(HttpStatus.BAD_REQUEST, "La solicitud tiene un formato inválido (revise números y fechas AAAA-MM-DD).");
    }

    @ExceptionHandler(DataAccessException.class)
    ResponseEntity<ApiError> baseDeDatos(DataAccessException e) {
        Throwable causa = e.getMostSpecificCause();
        if (causa instanceof SQLException sql) {
            String mensaje = limpiar(sql.getMessage());
            if ("45000".equals(sql.getSQLState())) {
                return respuesta(HttpStatus.UNPROCESSABLE_CONTENT, mensaje);
            }
            Matcher dup = DUPLICADO.matcher(mensaje);
            if (dup.find()) {
                return respuesta(HttpStatus.CONFLICT,
                        RESTRICCIONES.getOrDefault(dup.group(1), "Ya existe un registro con esos datos."));
            }
            Matcher chk = CONSTRAINT.matcher(mensaje);
            if (chk.find() && RESTRICCIONES.containsKey(chk.group(1))) {
                return respuesta(HttpStatus.UNPROCESSABLE_CONTENT, RESTRICCIONES.get(chk.group(1)));
            }
            if (sql.getSQLState() != null && sql.getSQLState().startsWith("23")) {
                return respuesta(HttpStatus.UNPROCESSABLE_CONTENT, "Los datos no cumplen las reglas de la base: " + mensaje);
            }
        }
        log.error("Error de base de datos", e);
        return respuesta(HttpStatus.INTERNAL_SERVER_ERROR, "Error de base de datos. Revise el registro del servidor.");
    }

    @ExceptionHandler(Exception.class)
    ResponseEntity<ApiError> general(Exception e) {
        if (e instanceof org.springframework.web.server.ResponseStatusException rse) {
            HttpStatus st = HttpStatus.valueOf(rse.getStatusCode().value());
            return respuesta(st, rse.getReason() != null ? rse.getReason() : st.getReasonPhrase());
        }
        if (e instanceof org.springframework.web.ErrorResponse er) {
            HttpStatus st = HttpStatus.valueOf(er.getStatusCode().value());
            String detalle = er.getBody().getDetail();
            return respuesta(st, detalle != null ? detalle : st.getReasonPhrase());
        }
        log.error("Error no controlado", e);
        return respuesta(HttpStatus.INTERNAL_SERVER_ERROR, "Error interno del servidor.");
    }

    /** El driver antepone "(conn=12) " al mensaje del SIGNAL. */
    static String limpiar(String mensaje) {
        if (mensaje == null) return "";
        return mensaje.replaceFirst("^\\(conn=\\d+\\)\\s*", "").trim();
    }

    private static ResponseEntity<ApiError> respuesta(HttpStatus estado, String mensaje) {
        return ResponseEntity.status(estado).body(ApiError.de(estado.value(), estado.getReasonPhrase(), mensaje));
    }
}
