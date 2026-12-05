/// Configuración de la conexión con el servidor.
///
/// La clave pública (anon) no se guarda en el código: se pasa al compilar o ejecutar:
///   flutter run --dart-define=ANON_KEY=sb_publishable_...
const String kApiBase = String.fromEnvironment(
  'API_BASE',
  defaultValue: 'https://jntpmzfendyqraxhwhvk.supabase.co/functions/v1',
);

const String kAnonKey = String.fromEnvironment('ANON_KEY');
