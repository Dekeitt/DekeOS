# ADR 0034 — Programas en su sitio e imagen para menos de 1 MiB

Estado: **aceptado**. Medidas en el [hito 33](../35-under-1mib.md).

## Contexto

El escritorio usaba 288 KiB pero no arrancaba con 1.024: la imagen se
carga en el segundo MiB porque QEMU reserva el primero para describir el hardware.
Además, cada programa estaba dos veces en RAM: en la imagen y copiado a sus páginas.

## Decisión

1. **Segunda imagen, `nano-persistent-low.elf`**, cargada a 64 KiB del inicio de la
   RAM. Necesita `-dtb` con la descripción sin relleno (7,5 KB en vez de 1 MiB), que
   genera `tests/compact_dtb.py`. La imagen normal no cambia: es la única que arranca
   sin ese archivo.
2. **Código y constantes sin copiar.** Los programas gráficos se guardan en páginas
   enteras de `.rodata`, rellenas con ceros, y se mapean desde ahí.
3. **Solo se presta lo que nunca se escribe.** El segmento debe ser de solo lectura,
   sin BSS, y ocupar páginas que pertenezcan enteras a la imagen del programa. Si no,
   se copia como antes. El kernel comprueba que la página es suya y de solo lectura, al
   cargar y otra vez al cerrar el programa.
4. **Datos y pila siguen siendo privados**, a cero al entregar y al recoger.

## Qué cambia en la protección

- Entre programas, nada: ninguno ve páginas de otro, y el kernel no tiene ningún alias
  escribible de lo prestado.
- Dentro de un programa gráfico, sus constantes y la cabecera ELF comparten páginas con
  el código. Siguen sin poder escribirse, pero ahora se pueden ejecutar. Separarlas
  costaría cuatro páginas más. W^X se mantiene: nada es a la vez escribible y ejecutable.
- La shell, IPC, el escritorio de un proceso y las autopruebas siguen separando
  constantes y código.

## Alternativas descartadas

- **Bajar la imagen normal**: QEMU no podría entregarle la descripción que genera.
- **Prestar código y constantes por separado**: ahorra 12 KiB en vez de 32.
- **Una página de constantes común**: cada programa vería las de los demás.
- **Liberar la copia de la imagen tras cargar**: mismo ahorro, con más pasos y sin
  poder volver a lanzar un programa.
