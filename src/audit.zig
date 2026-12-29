//! Cuándo repetir comprobaciones de invariantes que solo el kernel puede romper.
//!
//! El aislamiento lo impone la MMU. Las auditorías (recorrer tablas, AT/PAR_EL1,
//! propiedad de marcos) confirman que las tablas dicen lo que deben decir. En
//! Release se hacen una vez por cada cambio de mapeos (ver virtual.epoch); en
//! Debug y en la imagen de pruebas, en cada conmutación y cada SVC, para seguir
//! detectando una corrupción intermedia. Nada que dependa de datos de EL0
//! (rangos, permisos, longitudes) se omite nunca en ningún modo.
const options = @import("boot_options");
pub const every_time = @import("builtin").mode == .Debug or options.probes;
