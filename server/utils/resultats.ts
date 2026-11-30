import type { H3Event } from 'h3'
import { serverSupabaseServiceRole } from '#supabase/server'

// Constat d'une publication (route du Boss ou cron) : reserver_resultats pose resultat_prevenu_le de chaque participant à prévenir,
// et seul l'appelant qui l'obtient envoie ; deux constats simultanés n'envoient qu'un e-mail par participant. Jamais bloquant :
// tout échec est journalisé par un code fixe, sans adresse ni message SMTP (qui peut la citer). Même motif que prevenirFin.
// shortcut: la marque est posée avant l'envoi (AD-12 : un e-mail perdu plutôt qu'un doublon) ; un envoi en échec n'est pas rejoué.
export async function prevenirResultats(event: H3Event, campagneId: string): Promise<number> {
  const config = useRuntimeConfig(event)
  const erreurConfig = erreurConfigCourriel(config)
  if (erreurConfig) {
    console.error('E-mail de résultats : rien n\'est réservé,', erreurConfig)
    return 0
  }
  const { data, error } = await serverSupabaseServiceRole(event).rpc('reserver_resultats', { p_campagne: campagneId })
  if (error) {
    console.error('E-mail de résultats : réservation en échec,', error.code)
    return 0
  }
  if (!data) return 0
  const { slug, titre, emails } = data as { slug: string; titre: string; emails: string[] }
  const { sujet, texte } = courrielResultats(config.siteUrl, slug, titre)
  const envois = await Promise.all(emails.map(async (email) => {
    try {
      await envoyerCourriel(config, email, sujet, texte)
      return true
    } catch (e) {
      // Le code de nodemailer (EAUTH, ECONNECTION…) seulement : le message peut citer l'adresse.
      const code = (e as { code?: unknown }).code
      console.error('E-mail de résultats : envoi en échec, e-mail perdu,', typeof code === 'string' ? code : 'sans code')
      return false
    }
  }))
  return envois.filter(Boolean).length
}
