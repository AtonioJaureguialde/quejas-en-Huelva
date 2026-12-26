-- Solo pruebas: sitio para todas las cuentas inventadas. La beta sigue cerrada, como en la web real.
update interno.ajustes set valor = '100000' where clave = 'beta_plazas';
notify pgrst, 'reload schema';
