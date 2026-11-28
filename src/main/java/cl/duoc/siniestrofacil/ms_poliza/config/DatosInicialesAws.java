package cl.duoc.siniestrofacil.ms_poliza.config;

import cl.duoc.siniestrofacil.ms_poliza.dto.AseguradoRequest;
import cl.duoc.siniestrofacil.ms_poliza.dto.AseguradoResponse;
import cl.duoc.siniestrofacil.ms_poliza.dto.CoberturaRequest;
import cl.duoc.siniestrofacil.ms_poliza.dto.PolizaRequest;
import cl.duoc.siniestrofacil.ms_poliza.model.TipoCobertura;
import cl.duoc.siniestrofacil.ms_poliza.repository.AseguradoRepository;
import cl.duoc.siniestrofacil.ms_poliza.service.AseguradoService;
import cl.duoc.siniestrofacil.ms_poliza.service.PolizaService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.CommandLineRunner;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Component;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;

/**
 * Carga un asegurado y una poliza vigente de ejemplo cuando la aplicacion corre en AWS Lambda
 * (perfil "aws") y la base esta vacia. Asi el endpoint GET /api/v1/polizas/vigencia?patente=ABCD12
 * responde con datos reales desde el primer despliegue (tanto con H2 en memoria como con RDS).
 */
@Component
@Profile("aws")
public class DatosInicialesAws implements CommandLineRunner {

    private static final Logger log = LoggerFactory.getLogger(DatosInicialesAws.class);

    private final AseguradoRepository aseguradoRepository;
    private final AseguradoService aseguradoService;
    private final PolizaService polizaService;

    public DatosInicialesAws(AseguradoRepository aseguradoRepository,
                             AseguradoService aseguradoService,
                             PolizaService polizaService) {
        this.aseguradoRepository = aseguradoRepository;
        this.aseguradoService = aseguradoService;
        this.polizaService = polizaService;
    }

    @Override
    public void run(String... args) {
        if (aseguradoRepository.count() > 0) {
            return;
        }
        AseguradoResponse asegurado = aseguradoService.registrar(new AseguradoRequest(
                19123456, "1","Asegurado de Ejemplo", "asegurado.demo@siniestrofacil.cl", "+56912345678"));

        LocalDate hoy = LocalDate.now();
        polizaService.emitir(new PolizaRequest(
                "ABCD12", "Toyota", "Yaris", 2022,
                hoy.minusMonths(1), hoy.plusYears(1),
                new BigDecimal("45990"), new BigDecimal("150000"),
                asegurado.id(),
                List.of(new CoberturaRequest(TipoCobertura.DANOS_PROPIOS, new BigDecimal("15000000")),
                        new CoberturaRequest(TipoCobertura.RESPONSABILIDAD_CIVIL, new BigDecimal("30000000")))));
        log.info("Perfil aws: se cargo un asegurado y una poliza vigente de ejemplo (patente ABCD12)");
    }
}
