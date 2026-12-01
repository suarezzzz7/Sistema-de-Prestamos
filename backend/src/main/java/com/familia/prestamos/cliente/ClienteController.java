package com.familia.prestamos.cliente;

import com.familia.prestamos.cliente.ClienteDtos.ActivoRequest;
import com.familia.prestamos.cliente.ClienteDtos.Cliente;
import com.familia.prestamos.cliente.ClienteDtos.ClienteRequest;
import com.familia.prestamos.seguridad.Sesion;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/api/clientes")
public class ClienteController {

    private final ClienteService clientes;
    private final Sesion sesion;

    public ClienteController(ClienteService clientes, Sesion sesion) {
        this.clientes = clientes;
        this.sesion = sesion;
    }

    @GetMapping
    public List<Cliente> buscar(@RequestParam(required = false) String q,
                                @RequestParam(defaultValue = "false") boolean incluirInactivos) {
        return clientes.buscar(q, incluirInactivos);
    }

    @GetMapping("/{id}")
    public Cliente obtener(@PathVariable long id) {
        return clientes.obtener(id);
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public Cliente crear(@Valid @RequestBody ClienteRequest req) {
        return clientes.crear(req, sesion.actual());
    }

    @PutMapping("/{id}")
    public Cliente actualizar(@PathVariable long id, @Valid @RequestBody ClienteRequest req) {
        return clientes.actualizar(id, req, sesion.actual());
    }

    @PatchMapping("/{id}/activo")
    public Cliente activo(@PathVariable long id, @RequestBody ActivoRequest req) {
        return clientes.cambiarActivo(id, req.activo(), sesion.actual());
    }
}
