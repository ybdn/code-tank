// Phase publique, calculée par la vue campagne_phase (story 2.2) : inscription et dépôt sont ouverts ensemble ; « prête »
// reste la délibération pour le public, « archivée » garde ses résultats.
export const LIBELLE_PHASE: Record<string, string> = {
  a_venir: 'Inscriptions à venir', inscriptions: 'Inscriptions et dépôts ouverts', depots_clos: 'Dépôts clos',
  deliberation: 'Délibération', prete: 'Délibération', publiee: 'Résultats publiés', archivee: 'Résultats publiés',
}
// Une ligne de la vue campagne_phase, et un critère du jury lu dans critere (AD-8).
export type CampagnePublique = {
  slug: string; titre: string; theme: string; brief: string; langages: string[]
  visibilite: 'publique' | 'invitation'; role_boss: 'juge' | 'joueur'; max_participants: number; places_restantes: number
  ouverture_inscriptions: string; cloture_depot: string; date_resultats: string; statut: string; phase: string; boss_pseudo: string
}
export type Critere = { cle: string; libelle: string; jure: string; poids: number; calcule: boolean }

// Campagne du Boss (story 2.1) : la forme renvoyée par /api/boss/[slug] et les libellés de ses actes (AD-2).
export type CampagneBoss = {
  id: string; slug: string; titre: string; theme: string; brief: string; langages: string[]
  visibilite: 'publique' | 'invitation'; role_boss: 'juge' | 'joueur'; max_participants: number
  ouverture_inscriptions: string; cloture_depot: string; date_resultats: string
  statut: string; regles_figees_le: string | null; bloquee_le: string | null; motif_blocage: string | null; cree_le: string
  // Lien secret d'une campagne sur invitation (story 2.4), nul pour une publique : lu par le Boss seul.
  jeton_invitation: string | null
  // Compte de l'appelant actif : sinon, ni réglage ni suppression.
  compte_actif: boolean
  // Inscrits (story 2.3) : dès le premier, la visibilité ne change plus.
  inscrits: number
  // Délibération (story 4.3) : plafond du dernier lancement, lancements faits (3 au plus), 4 derniers caractères de la clé rangée.
  plafond_usd: number | null; lancements: number; cle_fin: string | null
  // E-mail « délibération terminée » (story 4.7) : posé à l'envoi, null avant.
  fin_prevenue_le: string | null
  // Publication des résultats (story 5.5) : posée par la base avec le passage à publiee, nulle avant.
  publiee_le: string | null
  // Dépôts (story 5.1, depots_du_boss) : en délibération ou prête ; alertes et archive pour le Boss juge seul, nulles pour le joueur.
  depots: DepotBoss[]
  // Classement (story 5.4) : en prête, pour le Boss joueur et le Boss juge verrouillé ; vide sinon.
  classement: LigneClassement[]
}
// Résultats d'un candidat (story 5.5, vues mon_entretien et rapport, route /api/campagnes/[slug]/resultat) : l'entretien avec le jury,
// puis le rapport. Une réplique masquée par le Boss est nulle. Les preuves sont des fichier:ligne.
export type EntretienJure = { jure: string; verdict: 'convaincu' | 'pas_convaincu'; replique: string | null; notes: { cle: string; libelle: string; note: number | null }[] }
export type Entretien = {
  campagne_id: string; slug: string; titre: string; participation_id: string; statut: LigneClassement['statut']
  score_agents: number | null; score: number | null; rang: number | null; decisions: LigneClassement['decisions']
  note_boss: number | null; commentaire_boss: string | null; demande: string | null; jures: EntretienJure[]
}
export type Preuve = { fichier: string; ligne: number; constat: string }
export type RapportJure = {
  jure: string; points_forts: string[]; a_ameliorer: string[]
  criteres: { cle: string; libelle: string; poids: number; note: number | null; justification: string | null; preuves: Preuve[] }[]
}
export type Rapport = { campagne_id: string; slug: string; participation_id: string; jures: RapportJure[] }
export type Resultat = { entretien: Entretien; rapport: Rapport }
// Une ligne du classement public d'une campagne publiée : rien du Boss juge (ni manipulation, ni vote).
export type LigneClassementPublique = Pick<LigneClassement, 'participation_id' | 'pseudo' | 'statut' | 'score_agents' | 'score' | 'rang' | 'podium' | 'decisions'>
  & { notes: { cle: string; libelle: string; note: number | null }[] | null }

// Une ligne de la vue classement : statut classe, echec (audit en échec), non_note ou disqualifie ; score et rang nuls hors classe.
// manipulation : pour le Boss juge seul. Les décisions portent leur justification (publique).
export type LigneClassement = {
  participation_id: string; pseudo: string | null; statut: 'classe' | 'echec' | 'non_note' | 'disqualifie'
  score_agents: number | null; score: number | null; rang: number | null; podium: boolean; a_departager: boolean; departage: boolean
  manipulation: boolean | null; decisions: { type: 'departage' | 'disqualification'; justification: string }[]
  // Note de chaque critère (story 5.5), nulle hors des dépôts classés.
  notes: { cle: string; libelle: string; note: number | null }[] | null
}
// Alertes d'intégrité regroupées par type (depots_du_boss) : nombre de fichiers et cinq exemples au plus.
export type AlerteIntegrite = { type: string; nb: number; exemples: { fichier: string; ligne?: number }[] }
export type DepotBoss = {
  participation_id: string; depot_id: string; pseudo: string | null
  alerte_manipulation: boolean | null; alertes_integrite: AlerteIntegrite[] | null; archive_disponible: boolean | null
  // Vote (story 5.2), pour le Boss juge seul : dépôt noté par le jury (son vote y est exigé au verrouillage), sa note et son
  // commentaire, votes verrouillés ; puis, une fois verrouillés seulement, les résultats du jury (nuls avant : vote à l'aveugle).
  note_jury: boolean | null; note_boss: number | null; commentaire_boss: string | null; votes_verrouilles: boolean | null
  jury: AuditJury[] | null
  // Répliques (story 5.3), en prete pour le Boss joueur et pour le Boss juge verrouillé ; nul sinon.
  repliques: Replique[] | null
}
export type Replique = { audit: string; jure: string; replique: string; masquee: boolean }
// Un audit terminé, tel que le Boss juge le lit après le verrouillage : jamais les preuves, points forts ni pistes.
export type AuditJury = {
  jure: string; verdict: 'convaincu' | 'pas_convaincu'; replique: string
  notes: { cle: string; libelle: string; note: number | null }[]
}
export const NOM_JURE: Record<string, string> = { sudo: 'Sudo', refacto: 'Refacto', lint: 'Lint', pitch: 'Pitch' }
export const VERDICT: Record<string, string> = { convaincu: 'Convaincu', pas_convaincu: 'Pas convaincu' }

// Progression du jury (story 4.7, progression_deliberation) : audits par statut et coût cumulé en dollars.
export type Progression = { termines: number; en_cours: number; echecs: number; a_envoyer: number; cout_usd: number }
export const STATUT_BOSS: Record<string, string> = {
  brouillon: 'Brouillon', ouverte: 'Ouverte', deliberation: 'Délibération', prete: 'Prête', publiee: 'Publiée', archivee: 'Archivée', expiree: 'Expirée',
}
export const STATUTS_ACTIFS = ['brouillon', 'ouverte', 'deliberation', 'prete']
// Brouillon échu et non bloqué : il ne compte plus comme campagne active, creer_campagne le fait passer en expiree.
export const brouillonEchu = (c: { statut: string; bloquee_le: string | null; date_resultats: string }, maintenant = Date.now()) =>
  c.statut === 'brouillon' && !c.bloquee_le && Date.parse(c.date_resultats) < maintenant

// Les dates se saisissent à l'heure de Paris, quel que soit le fuseau du navigateur.
const champLocal = new Intl.DateTimeFormat('sv-SE', {
  timeZone: 'Europe/Paris', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
})
// « 1 décembre 2026 à 09:30 », heure de Paris : la même au rendu serveur et dans le navigateur.
const dateLongue = new Intl.DateTimeFormat('fr-FR', { timeZone: 'Europe/Paris', dateStyle: 'long', timeStyle: 'short' })
export const dateParis = (iso: string) => dateLongue.format(new Date(iso))
// « 2026-12-01T09:30 » : la valeur d'un champ datetime-local.
export const versChampLocal = (iso: string) => champLocal.format(new Date(iso)).replace(' ', 'T')
// Inverse de versChampLocal. Le décalage est recalculé à l'instant trouvé pour tomber juste autour du changement d'heure.
export function depuisChampLocal(local: string): string {
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(local)) return ''
  const t = Date.parse(`${local}:00Z`)
  if (Number.isNaN(t)) return ''
  const decalage = (instant: number) => Date.parse(`${versChampLocal(new Date(instant).toISOString())}:00Z`) - instant
  const iso = new Date(t - decalage(t - decalage(t))).toISOString()
  // Une date impossible (30 février, normalisée par Date.parse) ou une heure absente à Paris (changement d'heure) ne
  // revient pas à la saisie : refusée.
  return versChampLocal(iso) === local ? iso : ''
}
