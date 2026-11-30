import { timingSafeEqual, createHash } from 'node:crypto'
import type { H3Event } from 'h3'
import { serverSupabaseServiceRole } from '#supabase/server'
import { SECRET_MIN } from './secret'

// Secret du planificateur (CRON_SECRET, le nom que l'hébergeur envoie), comparé en temps constant. Sinon : 404.
export function verifierCron(event: H3Event) {
  const secret = process.env.CRON_SECRET ?? ''
  const recu = getRequestHeader(event, 'authorization') ?? ''
  const h = (v: string) => createHash('sha256').update(v).digest()
  if (secret.length < SECRET_MIN || !timingSafeEqual(h(recu), h(`Bearer ${secret}`))) {
    throw createError({ statusCode: 404, statusMessage: 'Not Found' })
  }
}

// Efface du bucket les chemins que rend une fonction de service (AD-11), par paquets : la base a déjà changé, un échec est journalisé
// par un code fixe (jamais un chemin) et n'arrête rien.
// shortcut: un objet dont l'effacement échoue reste dans le bucket et n'est pas retenté ; à revoir avec objets_abandonnes (story 6.6).
export async function effacerObjets(event: H3Event, chemins: string[]) {
  const stockage = serverSupabaseServiceRole(event).storage.from('depots')
  for (let i = 0; i < chemins.length; i += 100) {
    const { error } = await stockage.remove(chemins.slice(i, i + 100))
    if (error) console.error('Effacement des archives : échec du stockage.')
  }
}
