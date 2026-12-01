package com.familia.prestamos.common;

import org.springframework.jdbc.core.ConnectionCallback;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.math.BigDecimal;
import java.sql.CallableStatement;
import java.sql.Date;
import java.sql.PreparedStatement;
import java.sql.Types;
import java.time.LocalDate;

/**
 * Llama a los procedimientos sp_* de la base.
 *
 * Los procedimientos abren y cierran su propia transacción (START TRANSACTION ... COMMIT), así que
 * se llaman SIEMPRE fuera de una transacción de Spring y en modo autocommit. Antes de cada llamada
 * se fija @ip_origen en la misma conexión para que la bitácora (log_auditoria) guarde la IP.
 */
@Component
public class Procedimientos {

    private final JdbcTemplate jdbc;

    public Procedimientos(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public long registrarPago(long idPrestamo, LocalDate fecha, BigDecimal monto, String obs, long idUsuario) {
        return registrarPago(idPrestamo, fecha, monto, obs, idUsuario, null);
    }

    /** v2.4: con clave de idempotencia (única en pago.clave_idempotencia; null = sin clave). */
    public long registrarPago(long idPrestamo, LocalDate fecha, BigDecimal monto, String obs, long idUsuario, String clave) {
        return conConexion((con) -> {
            try (CallableStatement cs = con.prepareCall("{CALL sp_registrar_pago_clave(?, ?, ?, ?, ?, ?, ?)}")) {
                cs.setLong(1, idPrestamo);
                cs.setDate(2, Date.valueOf(fecha));
                cs.setBigDecimal(3, monto);
                cs.setString(4, obs);
                cs.setLong(5, idUsuario);
                cs.setString(6, clave);
                cs.registerOutParameter(7, Types.INTEGER);
                cs.execute();
                return cs.getLong(7);
            }
        });
    }

    public record ResultadoRefinanciamiento(long idPrestamoNuevo, long idPagoCierre) {}

    /**
     * v2.4: refinancia en UNA transacción de la base (sp_refinanciar_prestamo): pago de cierre, préstamo
     * nuevo con sus socios, devolución a socios saldada y registro del refinanciamiento. Si algo falla,
     * la base deshace todo.
     */
    public ResultadoRefinanciamiento refinanciarPrestamo(long idPrestamo, LocalDate fecha, BigDecimal montoCierre,
                                                         BigDecimal montoAdicional, BigDecimal tasaNueva,
                                                         LocalDate primerCobro, String motivo, String obsPago,
                                                         String obsPrestamo, long idUsuario) {
        return conConexion((con) -> {
            try (CallableStatement cs = con.prepareCall("{CALL sp_refinanciar_prestamo(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)}")) {
                cs.setLong(1, idPrestamo);
                cs.setDate(2, Date.valueOf(fecha));
                cs.setBigDecimal(3, montoCierre);
                cs.setBigDecimal(4, montoAdicional);
                cs.setBigDecimal(5, tasaNueva);
                cs.setDate(6, Date.valueOf(primerCobro));
                cs.setString(7, motivo);
                cs.setString(8, obsPago);
                cs.setString(9, obsPrestamo);
                cs.setLong(10, idUsuario);
                cs.registerOutParameter(11, Types.INTEGER);
                cs.registerOutParameter(12, Types.INTEGER);
                cs.execute();
                return new ResultadoRefinanciamiento(cs.getLong(11), cs.getLong(12));
            }
        });
    }

    public void anularPago(long idPago, String motivo, long idUsuario) {
        llamar("{CALL sp_anular_pago(?, ?, ?)}", idPago, motivo, idUsuario);
    }

    public void cambiarFechaCobro(long idPrestamo, LocalDate nuevaFecha, String motivo, long idUsuario) {
        llamar("{CALL sp_cambiar_fecha_cobro(?, ?, ?, ?)}", idPrestamo, Date.valueOf(nuevaFecha), motivo, idUsuario);
    }

    public void declararIncobrable(long idPrestamo, String motivo, long idUsuario) {
        llamar("{CALL sp_declarar_incobrable(?, ?, ?)}", idPrestamo, motivo, idUsuario);
    }

    public void anularPrestamo(long idPrestamo, String motivo, long idUsuario) {
        llamar("{CALL sp_anular_prestamo(?, ?, ?)}", idPrestamo, motivo, idUsuario);
    }

    public void liquidarObligacion(long idObligacion, LocalDate fecha, long idUsuario) {
        llamar("{CALL sp_liquidar_obligacion(?, ?, ?)}", idObligacion, fecha == null ? null : Date.valueOf(fecha), idUsuario);
    }

    public record ResultadoLiquidacion(int cantidad, BigDecimal total) {}

    public ResultadoLiquidacion liquidarCuenta(long idDeudor, long idAcreedor, LocalDate fechaCorte, long idUsuario) {
        return conConexion((con) -> {
            try (CallableStatement cs = con.prepareCall("{CALL sp_liquidar_cuenta(?, ?, ?, ?, ?, ?)}")) {
                cs.setLong(1, idDeudor);
                cs.setLong(2, idAcreedor);
                cs.setDate(3, fechaCorte == null ? null : Date.valueOf(fechaCorte));
                cs.setLong(4, idUsuario);
                cs.registerOutParameter(5, Types.INTEGER);
                cs.registerOutParameter(6, Types.DECIMAL);
                cs.execute();
                return new ResultadoLiquidacion(cs.getInt(5), cs.getBigDecimal(6));
            }
        });
    }

    /**
     * Devengo diario. Usa un candado con nombre (GET_LOCK) para que dos ejecuciones simultáneas
     * (el programador y un clic del administrador, o dos instancias del backend) no corran a la vez.
     * Aunque corrieran, la base no duplica: sp_devengar_intereses solo crea los meses que faltan y hay
     * índices únicos por (préstamo, número de mes) y un solo interés MENSUAL vigente por mes.
     *
     * @return true si se ejecutó, false si otra ejecución tenía el candado.
     */
    public boolean devengarIntereses(LocalDate fechaCorte, long idUsuario) {
        return conConexion((con) -> {
            boolean tengo;
            try (PreparedStatement ps = con.prepareStatement("SELECT GET_LOCK('prestamos_familiar.devengo', 30)");
                 var rs = ps.executeQuery()) {
                tengo = rs.next() && rs.getInt(1) == 1;
            }
            if (!tengo) return false;
            try (CallableStatement cs = con.prepareCall("{CALL sp_devengar_intereses(?, ?)}")) {
                cs.setDate(1, Date.valueOf(fechaCorte));
                cs.setLong(2, idUsuario);
                cs.execute();
            } finally {
                try (PreparedStatement ps = con.prepareStatement("SELECT RELEASE_LOCK('prestamos_familiar.devengo')")) {
                    ps.execute();
                }
            }
            return true;
        });
    }

    private void llamar(String sql, Object... params) {
        conConexion((con) -> {
            try (CallableStatement cs = con.prepareCall(sql)) {
                for (int i = 0; i < params.length; i++) {
                    cs.setObject(i + 1, params[i]);
                }
                cs.execute();
            }
            return null;
        });
    }

    private <T> T conConexion(ConnectionCallback<T> accion) {
        if (TransactionSynchronizationManager.isActualTransactionActive()) {
            // Un START TRANSACTION dentro de otra transacción haría COMMIT implícito de lo anterior.
            throw new IllegalStateException("Los procedimientos sp_* se llaman fuera de una transacción de Spring.");
        }
        return jdbc.execute((ConnectionCallback<T>) con -> {
            try (PreparedStatement ps = con.prepareStatement("SET @ip_origen = ?")) {
                ps.setString(1, Bitacora.ipActual());
                ps.execute();
            }
            return accion.doInConnection(con);
        });
    }

}
