import type { H3Event } from 'h3'
import { serverSupabaseServiceRole } from '#supabase/server'

// E-mails du cycle de vie envoyés par le cron (AD-12), même motif que prevenirFin : reserver_envoi pose la marque avant l'envoi,
// seul l'appelant qui l'obtient envoie, tout échec est journalisé par un code fixe sans adresse ni message SMTP.
// shortcut: la marque est posée avant l'envoi (un e-mail perdu plutôt qu'un doublon) ; un envoi en échec n'est pas rejoué.
async function reserver(event: H3Event, campagneId: string, type: 'rappel' | 'expiration') {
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

// Rappel du Boss, 3 jours avant l'échéance (story 6.2) : vrai si l'e-mail est parti.
export async function prevenirRappel(event: H3Event, campagneId: string): Promise<boolean> {
  const r = await reserver(event, campagneId, 'rappel')
  if (!r) return false
  const { slug, titre, email, etape, date_resultats } = r.data as { slug: string; titre: string; email: string; etape: EtapeRappel; date_resultats: string }
  const { sujet, texte } = courrielRappel(r.config.siteUrl, slug, titre, etape, date_resultats)
  return envoyer(r.config, 'rappel', email, sujet, texte)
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

// « Suppression dans 30 jours sans connexion » (story 6.5) : reserver_inactivite pose la marque du compte et rend son adresse,
// que seul l'appelant qui l'obtient écrit. Vrai si l'e-mail est parti.
export async function prevenirInactivite(event: H3Event, compteId: string): Promise<boolean> {
  const config = useRuntimeConfig(event)
  const erreurConfig = erreurConfigCourriel(config)
  if (erreurConfig) {
    console.error('E-mail d\'inactivité : rien n\'est réservé,', erreurConfig)
    return false
  }
  const { data, error } = await serverSupabaseServiceRole(event).rpc('reserver_inactivite', { p_compte: compteId })
  if (error) {
    console.error('E-mail d\'inactivité : réservation en échec,', error.code)
    return false
  }
  if (!data) return false
  const { sujet, texte } = courrielInactivite(config.siteUrl)
  return envoyer(config, 'inactivité', data, sujet, texte)
}

// « Tu es dans Code Tank » (story 7.2) aux comptes que faire_entrer vient de faire entrer : la marque entree_prevenue_le est déjà posée
// par la fonction, qui rend les adresses ; le nombre d'e-mails partis. Un envoi en échec n'est pas rejoué (même limite que ci-dessus).
export async function prevenirEntrees(event: H3Event, adresses: string[], motif: string): Promise<number> {
  const config = useRuntimeConfig(event)
  const { sujet, texte } = courrielEntree(motif)
  const envois = await Promise.all(adresses.map((a) => envoyer(config, 'entrée', a, sujet, texte)))
  return envois.filter(Boolean).length
}

// E-mail de suspension ou de rétablissement (story 7.3) au compte que la fonction vient de passer d'état : un seul envoi direct, sans marque
// (une action de ybdn = un e-mail ; un envoi en échec n'est pas rejoué, même limite que ci-dessus). Vrai si l'e-mail est parti.
export async function prevenirModeration(event: H3Event, adresse: string | null, courriel: { sujet: string; texte: string }): Promise<boolean> {
  return adresse ? envoyer(useRuntimeConfig(event), 'modération', adresse, courriel.sujet, courriel.texte) : false
}
