package com.familia.prestamos.common;

import com.familia.prestamos.config.AppProperties;
import org.springframework.stereotype.Component;

import java.time.LocalDate;

/** "Hoy" en la zona horaria de la familia (Lima), igual que CURDATE() en la base. */
@Component
public class Reloj {
    private final AppProperties props;

    public Reloj(AppProperties props) {
        this.props = props;
    }

    public LocalDate hoy() {
        return LocalDate.now(props.zona());
    }
}
