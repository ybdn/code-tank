import { serverSupabaseServiceRole } from '#supabase/server'

// Appelée une fois par jour par le planificateur de l'hébergeur (vercel.json). Les tâches de conservation arrivent avec le schéma
// qu'elles purgent (epic 6) : expiration des campagnes échues et archivage 30 jours après la publication (chaque fonction SQL traite
// 50 campagnes au plus par passage, le reste attend le suivant), e-mails d'expiration et de rappel, comptes inactifs depuis 24 mois (story 6.5 : prévenus
// puis supprimés 30 jours après, 50 au plus à chaque étape), purges du débit, des journaux et des envois abandonnés (story 6.6). Un échec d'une tâche est
// journalisé par code et ne fait pas échouer les autres. Elle déclenche aussi le jury, filet d'AD-7 si un appel après dépôt s'est perdu ; sans
// attendre sa réponse ni échouer avec lui (appelerJury ne lève jamais). Elle clôture enfin toute clé du Boss de plus de 48 h ou
// dont la campagne n'est plus en délibération (story 4.6, AD-4 (4)), et prévient le Boss d'une délibération terminée (story 4.7). Réponse : des compteurs, jamais une donnée personnelle.
export default defineEventHandler(async (event) => {
  verifierCron(event)
  event.waitUntil(appelerJury(event, 'cron'))
  const service = serverSupabaseServiceRole(event)
  // Campagnes échues (story 6.1) et publiées depuis plus de 30 jours (story 6.3) : la base change d'état, le cron efface les chemins rendus.
  const passer = async (nom: string, rpc: 'expirer_echues' | 'archiver_echues'): Promise<number> => {
    try {
      const { data, error } = await service.rpc(rpc)
      if (error) throw error
      const { chemins, ...compteurs } = data as { chemins: string[]; expirees?: number; archivees?: number }
      await effacerObjets(event, chemins)
      return compteurs.expirees ?? compteurs.archivees ?? 0
    } catch (e) {
      console.error(`${nom} : échec,`, (e as { code?: string }).code ?? 'sans code')
      return 0
    }
  }
  // E-mails réservés un à un (AD-12) : « campagne expirée » (story 6.1) puis rappel du Boss (story 6.2).
  const prevenir = async <T>(nom: string, rpc: 'expirations_a_prevenir' | 'rappels_a_prevenir', envoyer: (id: string) => Promise<T>) => {
    const { data, error } = await service.rpc(rpc)
    if (error) console.error(`${nom} : liste en échec,`, error.code)
    return Promise.all(((data ?? []) as string[]).map(envoyer))
  }
  const expirees = await passer('Expiration des campagnes', 'expirer_echues')
  const archivees = await passer('Archivage des campagnes', 'archiver_echues')
  // Comptes inactifs (story 6.5) : marque remise à nul pour qui s'est reconnecté, e-mail aux nouveaux inactifs, suppression de ceux prévenus
  // depuis plus de 30 jours. Avant les e-mails d'expiration : la suppression d'un Boss expire sa campagne, dont ce passage prévient les participants.
  const reconnectes = await service.rpc('reinitialiser_inactivite')
  if (reconnectes.error) console.error('Marques d\'inactivité : remise à nul en échec,', reconnectes.error.code)
  const inactifs = await service.rpc('inactifs_a_prevenir')
  if (inactifs.error) console.error('Liste des comptes à prévenir : échec,', inactifs.error.code)
  const comptesPrevenus = (await Promise.all(((inactifs.data ?? []) as string[]).map((id) => prevenirInactivite(event, id)))).filter(Boolean).length
  const aSupprimer = await service.rpc('inactifs_a_supprimer')
  if (aSupprimer.error) console.error('Liste des comptes à supprimer : échec,', aSupprimer.error.code)
  let comptesSupprimes = 0
  // Un par un : chaque suppression verrouille des campagnes, efface des fichiers et appelle Auth. Un échec n'arrête pas les suivants.
  for (const id of (aSupprimer.data ?? []) as string[]) {
    try {
      await effacerCompte(event, id)
      comptesSupprimes++
    } catch (e) {
      console.error('Suppression d\'un compte inactif : échec,', (e as { code?: string }).code ?? 'sans code')
    }
  }
  // Purges (story 6.6) : débit de plus de 24 h, journaux d'une campagne terminée depuis un an, envois abandonnés (réceptions refusées,
  // objets du bucket effacés). Chacune échoue seule.
  const purger = async (nom: string, rpc: 'purger_debit' | 'purger_journaux'): Promise<number> => {
    const { data, error } = await service.rpc(rpc)
    if (error) console.error(`${nom} : échec,`, error.code)
    return data ?? 0
  }
  const debitPurge = await purger('Purge du débit', 'purger_debit')
  const journauxPurges = await purger('Purge des journaux', 'purger_journaux')
  let receptionsRefusees = 0
  try {
    const { data, error } = await service.rpc('objets_abandonnes')
    if (error) throw error
    const { refusees, chemins } = data as { refusees: number; chemins: string[] }
    await effacerObjets(event, chemins)
    receptionsRefusees = refusees
  } catch (e) {
    console.error('Envois abandonnés : échec,', (e as { code?: string }).code ?? 'sans code')
  }
  const expirations = (await prevenir('E-mail d\'expiration', 'expirations_a_prevenir', (id) => prevenirExpiration(event, id))).reduce((a, b) => a + b, 0)
  const rappels = (await prevenir('E-mail de rappel', 'rappels_a_prevenir', (id) => prevenirRappel(event, id))).filter(Boolean).length
  const { data, error } = await serverSupabaseServiceRole(event).rpc('cloturer_cles_expirees')
  if (error) {
    console.error('Clôture des clés expirées :', error.code)
    throw createError({ statusCode: 500, message: 'Les clés expirées n\'ont pas pu être clôturées.' })
  }
  // Campagnes prete dont le Boss n'est pas prévenu (story 4.7, AD-12) : une réservation et un e-mail chacune. Un échec ne fait
  // pas échouer le cron (journalisé par code, sans adresse).
  const fins = await serverSupabaseServiceRole(event).rpc('fins_a_prevenir')
  if (fins.error) console.error('Liste des fins à prévenir :', fins.error.code)
  const envois = await Promise.all(((fins.data ?? []) as string[]).map((id) => prevenirFin(event, id)))
  // Campagnes publiées dont des participants ne sont pas prévenus (story 5.5) : filet si le constat de la route de publication a échoué.
  const resultats = await serverSupabaseServiceRole(event).rpc('resultats_a_prevenir')
  if (resultats.error) console.error('Liste des résultats à prévenir :', resultats.error.code)
  const courriels = await Promise.all(((resultats.data ?? []) as string[]).map((id) => prevenirResultats(event, id)))
  return { ...(data as { cles_cloturees: number; echecs: number }), fins_prevenues: envois.filter(Boolean).length, resultats_prevenus: courriels.reduce((a, b) => a + b, 0),
    expirees, archivees, expirations_prevenues: expirations, rappels_prevenus: rappels, comptes_prevenus: comptesPrevenus, comptes_supprimes: comptesSupprimes,
    debit_purge: debitPurge, journaux_purges: journauxPurges, receptions_refusees: receptionsRefusees }
})
