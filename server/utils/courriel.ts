import { createTransport } from 'nodemailer'

// Expéditeur de Code Tank (entreprise/identite.md).
const EXPEDITEUR = 'Code Tank by ybdn.io <code-tank@ybdn.io>'

type Config = { siteUrl: string; smtp: { host: string; port: number | string; user: string; pass: string } }

// Délais courts : un SMTP injoignable ne doit pas retenir la requête pendant des minutes.
function transport({ host, port, user, pass }: Config['smtp']) {
  const p = Number(port)
  return createTransport({
    host,
    port: p,
    secure: p === 465,
    requireTLS: !['127.0.0.1', 'localhost'].includes(host),
    connectionTimeout: 10_000,
    greetingTimeout: 10_000,
    ...(user ? { auth: { user, pass } } : {}),
  })
}

// Configuration d'envoi en défaut : le message à lever ou journaliser (aucune donnée personnelle), null si elle est complète.
// Un appelant qui réserve un envoi (AD-12) la vérifie avant la réservation, pour qu'une configuration manquante ne consomme pas la marque.
export function erreurConfigCourriel(config: Config) {
  if (!/^https?:\/\/[^/]+/.test(config.siteUrl)) return 'NUXT_SITE_URL manquante ou invalide (URL absolue attendue).'
  if (!config.smtp.host) return 'NUXT_SMTP_HOST manquante.'
  return null
}

// Garde des routes admin : configuration d'envoi en défaut, 500 avant toute écriture (`journal` : le préfixe journalisé, `message` : la réponse).
export function exigerCourriel(config: Config, journal: string, message: string) {
  const erreur = erreurConfigCourriel(config)
  if (!erreur) return
  console.error(journal, erreur)
  throw createError({ statusCode: 500, message })
}

// E-mail texte à un destinataire, signé. Lève si la configuration ou l'envoi sont en défaut ; l'appelant ne journalise
// jamais le message d'erreur SMTP, qui peut citer l'adresse.
export async function envoyerCourriel(config: Config, to: string, sujet: string, texte: string) {
  const erreur = erreurConfigCourriel(config)
  if (erreur) throw new Error(erreur)
  await transport(config.smtp).sendMail({ from: EXPEDITEUR, to, subject: sujet, text: `Bonjour,\n\n${texte}\n\n${config.siteUrl}\n\nCode Tank by ybdn.io` })
}

// E-mail « délibération terminée » au Boss (story 4.7, AD-12, SPECS § 11) : objet et texte. Le titre est un texte reçu : sans
// retour à la ligne (un en-tête Subject n'en porte pas). Lien direct vers l'espace du Boss, sans aucun paramètre de pistage.
export function courrielFin(siteUrl: string, slug: string, titre: string) {
  const t = titre.replace(/[\r\n\u0085\u2028\u2029]+/g, ' ').trim()
  return {
    sujet: `Code Tank — ${t} : la délibération est terminée`,
    texte: `Le jury a fini de délibérer sur ta campagne « ${t} ». Relis les répliques, puis publie les résultats :\n${siteUrl.replace(/\/+$/, '')}/boss/${slug}`,
  }
}

// E-mail « résultats publiés » au candidat (story 5.5, AD-12, SPECS § 11) : objet et texte, mêmes précautions que courrielFin.
// Un seul lien, vers la page de résultats, où se lisent l'entretien et le rapport ; aucun paramètre de pistage.
export function courrielResultats(siteUrl: string, slug: string, titre: string) {
  const t = titre.replace(/[\r\n\u0085\u2028\u2029]+/g, ' ').trim()
  return {
    sujet: `Code Tank — ${t} : les résultats sont publiés`,
    texte: `Les résultats de la campagne « ${t} » sont publiés. Lis ton entretien avec le jury, ton rapport et le classement :\n${siteUrl.replace(/\/+$/, '')}/campagnes/${slug}/resultat`,
  }
}

// E-mail « campagne expirée » (story 6.1, AD-12, SPECS § 11) : objet et texte, au Boss ou à un participant. Mêmes précautions que
// courrielFin. Pas de lien : la campagne n'a plus de page ; le pied de l'e-mail renvoie au site.
export function courrielExpiration(titre: string, boss: boolean) {
  const t = titre.replace(/[\r\n\u0085\u2028\u2029]+/g, ' ').trim()
  return {
    sujet: `Code Tank — ${t} : la campagne a expiré`,
    texte: boss
      ? `Ta campagne « ${t} » a expiré : sa date de résultats est passée sans publication. Rien n'est publié, les archives déposées et ta clé Anthropic, si tu en avais confié une, sont effacées. Tu peux créer une nouvelle campagne quand tu veux.`
      : `La campagne « ${t} » a expiré sans publier de résultats. Ton archive de code est effacée de Code Tank et rien n'est publié.`,
  }
}

const RESTE_A_FAIRE = {
  lancer: 'Lance la délibération : elle ne part plus moins de 2 jours avant cette date.',
  deliberation: 'La délibération est en cours : suis-la, termine-la si elle reste bloquée, relis les répliques puis publie les résultats.',
  voter: 'Les audits sont terminés : vote pour chaque dépôt, verrouille tes votes, relis les répliques puis publie les résultats.',
  publier: 'Les audits sont terminés : relis les répliques puis publie les résultats.',
}
export type EtapeRappel = keyof typeof RESTE_A_FAIRE

// E-mail de rappel au Boss, 3 jours avant l'échéance (story 6.2, AD-12) : ce qui reste à faire selon l'étape. `date` : la date des
// résultats, au format ISO. Lien direct vers l'espace du Boss, sans paramètre de pistage.
export function courrielRappel(siteUrl: string, slug: string, titre: string, etape: EtapeRappel, date: string) {
  const t = titre.replace(/[\r\n\u0085\u2028\u2029]+/g, ' ').trim()
  const jour = new Date(date).toLocaleString('fr-FR', { timeZone: 'Europe/Paris', dateStyle: 'long', timeStyle: 'short' })
  return {
    sujet: `Code Tank — ${t} : plus que 3 jours avant l'échéance`,
    texte: `Ta campagne « ${t} » expire le ${jour} si ses résultats ne sont pas publiés : les archives déposées seront alors effacées et rien ne sera publié. ${RESTE_A_FAIRE[etape]}\n${siteUrl.replace(/\/+$/, '')}/boss/${slug}`,
  }
}

// E-mail « suppression dans 30 jours sans connexion » (story 6.5, AD-12, SPECS § 11) : objet et texte. Un seul lien, vers « Mon compte » :
// s'y connecter suffit à garder le compte. Aucun paramètre de pistage.
export function courrielInactivite(siteUrl: string) {
  return {
    sujet: 'Code Tank — ton compte sera supprimé dans 30 jours',
    texte: `Tu ne t'es pas connecté à Code Tank depuis plus de 24 mois. Sans connexion de ta part dans les 30 jours, ton compte sera supprimé : tes dépôts non publiés sont effacés et, sur une campagne publiée, ta ligne du classement reste sous « candidat supprimé », avec tes notes. Pour garder ton compte, il suffit de te connecter avec GitHub :\n${siteUrl.replace(/\/+$/, '')}/compte`,
  }
}

// E-mail « Tu es dans Code Tank » (story 7.2, AD-12, SPECS § 11) : objet et texte, avec le motif de ybdn (texte saisi, dans le corps
// seulement). Pas de lien propre : le pied de l'e-mail renvoie au site. Aucun paramètre de pistage.
export function courrielEntree(motif: string) {
  return {
    sujet: 'Tu es dans Code Tank',
    texte: `Ton compte Code Tank est ouvert : tu peux désormais créer des campagnes, t'inscrire à celles des autres et y déposer ton code. Ton pseudo est maintenant figé.\n\nMotif de ybdn : ${motif}`,
  }
}

// E-mails de modération d'un compte (story 7.3, AD-12, SPECS § 11) : le motif de ybdn (texte saisi) figure dans le corps seulement,
// jamais dans l'objet. La suspension donne le recours (support@ybdn.io). Pas de lien, aucun paramètre de pistage.
export function courrielSuspension(motif: string) {
  return {
    sujet: 'Ton compte Code Tank est suspendu',
    texte: `Ton compte Code Tank est suspendu : tu ne peux plus créer de campagne, t'inscrire ni déposer de code, et ta campagne en cours, si tu en avais une, a expiré. Tes résultats déjà publiés restent affichés.\n\nMotif de ybdn : ${motif}\n\nTu veux contester cette décision ? Écris à support@ybdn.io.`,
  }
}

export function courrielRetablissement(motif: string) {
  return {
    sujet: 'Ton compte Code Tank est rétabli',
    texte: `Ton compte Code Tank est rétabli : tu peux de nouveau créer des campagnes, t'inscrire et déposer ton code. Une campagne expirée à ta suspension le reste.\n\nMotif de ybdn : ${motif}`,
  }
}

// E-mails de modération d'une campagne (story 7.4) au Boss : le motif de ybdn dans le corps seulement ; le blocage donne le recours.
export function courrielBlocage(titre: string, motif: string) {
  return {
    sujet: 'Ta campagne Code Tank est bloquée',
    texte: `Ta campagne « ${titre} » est bloquée : elle n'apparaît plus publiquement et plus aucune action n'y est possible. Rien n'est supprimé et la date des résultats continue de courir.\n\nMotif de ybdn : ${motif}\n\nTu veux contester cette décision ? Écris à support@ybdn.io.`,
  }
}

export function courrielDeblocage(titre: string, motif: string) {
  return {
    sujet: 'Ta campagne Code Tank est débloquée',
    texte: `Ta campagne « ${titre} » est débloquée : elle reprend là où elle s'était arrêtée, tu peux relancer ou terminer la délibération si elle était en cours. Si la date des résultats est passée entre-temps, elle expirera.\n\nMotif de ybdn : ${motif}`,
  }
}

// E-mail « suite d'un signalement » (story 7.1) à l'auteur : la décision de ybdn dans le corps seulement, sans le motif qu'il a écrit.
export function courrielSignalement(titre: string, decision: string) {
  return {
    sujet: 'Suite de ton signalement sur Code Tank',
    texte: `Merci de ton signalement de la campagne « ${titre} ». Nous l'avons examiné.\n\nDécision de ybdn : ${decision}`,
  }
}
