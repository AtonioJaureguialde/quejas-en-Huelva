# Correos admitidos al registrarse

Pedido por Antonio el 22-12-2026: nadie se registra con un correo temporal o no lícito y no hay correos duplicados.
Todo se comprueba en la base de datos (`supabase/migrations/20261225000001_correos_temporales.sql`), no solo en el formulario.

| Caso | Qué pasa |
|---|---|
| Dominio temporal (yopmail.com y sus subdominios) o imposible (`x@nada.test`) | No se crea la cuenta y se avisa en el campo del correo |
| Correo inexistente | La cuenta no se activa: hay que abrir el enlace que llega al buzón |
| El mismo correo exacto | Supabase no crea otra cuenta; la respuesta es igual que en un alta normal |
| El mismo buzón escrito de otra forma (`ana.gil@gmail.com`, `anagil+x@gmail.com`) | Se envía el correo, pero la cuenta no se activa. Solo se entera quien abre ese buzón |
| Correo expulsado, también con variantes | No se crea la cuenta |

- **Mismo buzón:** Gmail (puntos, `+algo` y googlemail.com), Outlook/Hotmail, iCloud y Proton (`+algo` y sus dominios equivalentes). En el resto cuenta el correo exacto, para no confundir a dos personas.
- **Excepción:** un correo que la administración ha invitado a mano puede ser una variante, para tener cuentas de prueba (`tucorreo+prueba@gmail.com`).
- **Alias de privacidad** (Apple, Firefox Relay, DuckDuckGo, SimpleLogin…): se admiten. Están como `permitido`, que manda sobre la lista pública.
- **Privacidad:** los correos no se envían a ningún servicio externo. De cada cuenta activada se guarda una huella SHA-256 del buzón (`interno.buzones`), que se borra con la cuenta.

## La lista de dominios

[disposable-email-domains](https://github.com/disposable-email-domains/disposable-email-domains), dominio público (CC0). La migración trae una copia (15-12-2026) y `interno.actualizar_correos_temporales()` descarga la última cada lunes con `pg_cron` y `http`. Si la descarga falla o es sospechosa (menos de 5.000 dominios o menos de la mitad de los que había), se queda la anterior. Ninguna lista está completa: un servicio temporal recién creado puede colarse hasta que lo añadan.

En *SQL Editor*:

```sql
-- Bloquear un dominio, o permitirlo siempre ('permitido')
insert into interno.dominios_correo values ('ejemplo.com', 'bloqueado') on conflict (dominio) do update set tipo = excluded.tipo;
-- Actualizar la lista ahora
select interno.actualizar_correos_temporales();
```

Pruebas: `supabase/tests/06_correos.sql`.
