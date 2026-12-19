export type Locale = 'es' | 'en'
const es = {
  product:'Digital Assets', guide:'Sistema de diseño', overview:'Fundamentos', components:'Componentes', status:'Estado del laboratorio',
  skip:'Saltar al contenido', laboratory:'Laboratorio local', noFunds:'Fondos reales deshabilitados', intro:'Una interfaz institucional clara, coherente y accesible.',
  palette:'Paleta corporativa', paletteDescription:'Contraste, superficies y estados semánticos.', typography:'Tipografía y datos', typeDescription:'Jerarquía de lectura y cifras tabulares.',
  headingExample:'Operaciones institucionales', bodyExample:'Cada operación conserva su contexto, alcance y estado verificable.',
  accent:'Acento corporativo', surface:'Superficie', ink:'Texto', success:'Correcto', warning:'Revisión', danger:'Error', info:'Información',
  buttons:'Acciones y estados', buttonsDescription:'Controles con foco visible y respuesta explícita.', primary:'Acción principal', secondary:'Acción secundaria', copy:'Copiar token', copied:'Token copiado', copyFailed:'No se pudo copiar', disabled:'No disponible',
  form:'Campos y selección', formDescription:'Validación local del catálogo; no envía datos al backend.', label:'Nombre del componente', placeholder:'Buscar componente', required:'Escribe un nombre para continuar.', choose:'Tipo de componente', optionAction:'Acción', optionInput:'Entrada', optionFeedback:'Estado', save:'Validar campo', saved:'Campo válido', clear:'Limpiar',
  feedback:'Mensajes y confirmación', feedbackDescription:'Información, error y confirmación accesibles.', openDialog:'Ver confirmación', dialogTitle:'Demostración de confirmación', dialogBody:'Esta acción muestra la respuesta del catálogo sin guardar datos ni cambiar preferencias.', cancel:'Cancelar', confirm:'Confirmar', confirmed:'Demostración confirmada',
  tokens:'Inventario de tokens', search:'Filtrar tokens', name:'Nombre', value:'Valor', empty:'No hay coincidencias.', sort:'Ordenar por nombre', tableCaption:'Tokens originales y semánticos',
  light:'Tema claro', dark:'Tema oscuro', language:'Idioma', theme:'Tema', refresh:'Actualizar estado', checking:'Comprobando servicio', ready:'Servicio disponible', unavailable:'Servicio no disponible', healthDescription:'Estado observado mediante el endpoint local de PostgreSQL y API.', backend:'Backend local', noTransactions:'Este catálogo no ejecuta operaciones financieras.',
  tabColors:'Colores', tabStates:'Estados', tokenDetails:'Valores CSS originales', stateDetails:'Estados con etiqueta, no solo color.', preview:'Vista de componentes', accessibility:'Accesibilidad', typographyNote:'Inter / Outfit con sustitución local cuando no están instaladas.'
} as const
type Key = keyof typeof es
const en: Record<Key,string> = {
  product:'Digital Assets',guide:'Design system',overview:'Foundations',components:'Components',status:'Laboratory status',
  skip:'Skip to content',laboratory:'Local laboratory',noFunds:'Real funds disabled',intro:'A clear, consistent and accessible institutional interface.',
  palette:'Corporate palette',paletteDescription:'Contrast, surfaces and semantic states.',typography:'Typography and data',typeDescription:'Reading hierarchy and tabular figures.',
  headingExample:'Institutional operations',bodyExample:'Every operation retains its context, scope and verifiable state.',
  accent:'Corporate accent',surface:'Surface',ink:'Text',success:'Success',warning:'Review',danger:'Error',info:'Information',
  buttons:'Actions and states',buttonsDescription:'Controls with visible focus and explicit feedback.',primary:'Primary action',secondary:'Secondary action',copy:'Copy token',copied:'Token copied',copyFailed:'Could not copy token',disabled:'Unavailable',
  form:'Inputs and selection',formDescription:'Local catalog validation; no data is sent to the backend.',label:'Component name',placeholder:'Search component',required:'Enter a name to continue.',choose:'Component type',optionAction:'Action',optionInput:'Input',optionFeedback:'Status',save:'Validate field',saved:'Valid field',clear:'Clear',
  feedback:'Messages and confirmation',feedbackDescription:'Accessible information, errors and confirmation.',openDialog:'View confirmation',dialogTitle:'Confirmation demonstration',dialogBody:'This action displays catalog feedback without saving data or changing preferences.',cancel:'Cancel',confirm:'Confirm',confirmed:'Demonstration confirmed',
  tokens:'Token inventory',search:'Filter tokens',name:'Name',value:'Value',empty:'No matches.',sort:'Sort by name',tableCaption:'Original and semantic tokens',
  light:'Light theme',dark:'Dark theme',language:'Language',theme:'Theme',refresh:'Refresh status',checking:'Checking service',ready:'Service available',unavailable:'Service unavailable',healthDescription:'Observed state from the local PostgreSQL-backed API endpoint.',backend:'Local backend',noTransactions:'This catalog does not perform financial operations.',
  tabColors:'Colors',tabStates:'States',tokenDetails:'Original CSS values',stateDetails:'States with labels, not color alone.',preview:'Component preview',accessibility:'Accessibility',typographyNote:'Inter / Outfit with local substitutes when unavailable.'
}
export const catalogs = {es,en}
export type Dictionary = Record<Key,string>
export function localeFromPath(path:string):Locale { return path.split('/')[1] === 'en' ? 'en' : 'es' }
export function initialTheme(): 'light'|'dark' {
  try { return localStorage.getItem('dda-theme')==='dark'?'dark':'light' } catch { return 'light' }
}
export function preferredLocale(): Locale {
  try {return localStorage.getItem('dda-locale')==='en'?'en':'es'} catch {return 'es'}
}
