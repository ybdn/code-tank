import type { H3Event } from 'h3'
import { serverSupabaseServiceRole } from '#supabase/server'

// E-mails du cycle de vie envoyés par le cron (AD-12), même motif que prevenirFin : reserver_envoi pose la marque avant l'envoi,
// seul l'appelant qui l'obtient envoie, tout échec est journalisé par un code fixe sans adresse ni message SMTP.
// shortcut: la marque est posée avant l'envoi (un e-mail perdu plutôt qu'un doublon) ; un envoi en échec n'est pas rejoué.
async function reserver(event: H3Event, campagneId: string, type: 'expiration') {
  const config = useRuntimeConfig(event)
  const erreurConfig = erreurConfigCourriel(config)
  if (erreurConfig) {
    console.error(`E-mail de ${type} : rien n'est réservé,`, erreurConfig)
    return null
  }
  const { data, error } = await serverSupabaseServiceRole(event).rpc('reserver_envoi', { p_campagne: campagneId, p_type: type })
  if (error) {
    console.error(`E-mail de ${type} : réservation en échec,`, error.code)
    return null
  }
  return data ? { config, data: data as Record<string, unknown> } : null
}

async function envoyer(config: ReturnType<typeof useRuntimeConfig>, type: string, adresse: string, sujet: string, texte: string) {
  try {
    await envoyerCourriel(config, adresse, sujet, texte)
    return true
  } catch (e) {
    // Le code de nodemailer (EAUTH, ECONNECTION…) seulement : le message peut citer l'adresse.
    const code = (e as { code?: unknown }).code
    console.error(`E-mail de ${type} : envoi en échec, e-mail perdu,`, typeof code === 'string' ? code : 'sans code')
    return false
  }
}

// « Campagne expirée » au Boss et aux participants inscrits (story 6.1) : le nombre d'e-mails partis.
export async function prevenirExpiration(event: H3Event, campagneId: string): Promise<number> {
  const r = await reserver(event, campagneId, 'expiration')
  if (!r) return 0
  const { titre, boss, candidats } = r.data as { titre: string; boss: string | null; candidats: string[] }
  const envois = await Promise.all([
    ...(boss ? [envoyer(r.config, 'expiration', boss, ...Object.values(courrielExpiration(titre, true)) as [string, string])] : []),
    ...candidats.map((c) => envoyer(r.config, 'expiration', c, ...Object.values(courrielExpiration(titre, false)) as [string, string])),
  ])
  return envois.filter(Boolean).length
}
