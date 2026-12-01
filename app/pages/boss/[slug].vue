<script setup lang="ts">
const route = useRoute()
const router = useRouter()
const slug = route.params.slug as string
// L'API répond 404 à tout autre compte que le Boss, visiteur compris : la page aussi.
const { data, error, refresh } = await useFetch<CampagneBoss>(`/api/boss/${encodeURIComponent(slug)}`)
if (error.value?.statusCode === 404) throw createError({ statusCode: 404, statusMessage: 'Page introuvable', fatal: true })
useHead({ title: () => data.value?.titre ?? 'Ma campagne' })

// Échue : date des résultats passée ; la base refuse alors toute action du Boss (campagne_vivante).
const echue = computed(() => !!data.value && Date.parse(data.value.date_resultats) < Date.now())
// Actions du Boss (réglage, suppression) : compte actif, campagne ni bloquée ni échue. La base revérifie tout.
const actif = computed(() => !!data.value && data.value.compte_actif && !data.value.bloquee_le && !echue.value)
// Réglable en brouillon ou ouverte, tant que les règles ne sont pas figées.
const reglable = computed(() => actif.value && ['brouillon', 'ouverte'].includes(data.value!.statut) && !data.value!.regles_figees_le)
// Ouvrable : brouillon d'un Boss actif, ni bloqué ni échu, dont la clôture des dépôts est à venir (sinon ouvrir_campagne refuse).
const clotureAVenir = computed(() => !!data.value && Date.parse(data.value.cloture_depot) > Date.now())
// Visible du public : ni brouillon, ni expirée, ni bloquée (vue campagne_phase).
const publiee = computed(() => !!data.value && !['brouillon', 'expiree'].includes(data.value.statut) && !data.value.bloquee_le)
// Pire cas de la délibération (story 4.2) et déjà dépensé par les lancements précédents (4.3) : relus quand le statut change
// (ouverture, lancement) et après un refus du lancement. Chargement et échec ont leur phrase.
// shortcut: montant lu à l'ouverture de la page, pas relu à la clôture des dépôts ni après un contrôle ; lancer_deliberation
// revérifie tout en SQL, et un refus (409) relit l'estimation.
const { data: estimation, status: etatEstimation, refresh: relireEstimation } = useFetch<{ disponible: true; pire_cas_usd: number; depense_usd: number } | { disponible: false; raison: string }>(
  `/api/boss/${encodeURIComponent(slug)}/estimation`, { lazy: true, watch: [() => data.value?.statut] })
const dollars = (n: number) => new Intl.NumberFormat('fr-FR', { style: 'currency', currency: 'USD' }).format(n)
const occupe = ref(false)
// Lancement (story 4.3) : plafond prérempli au pire cas (avec le déjà dépensé) arrondi au dollar supérieur. La clé reste dans ce champ
// seulement : jamais relue du serveur, effacée après le lancement.
const plafond = ref('')
const cle = ref('')
// La clé ne reste pas dans le champ quand le formulaire disparaît sans succès (clé déjà rangée par ailleurs).
watch(() => data.value?.cle_fin, (fin) => { if (fin) cle.value = '' })
const engagements = ref<boolean[]>(ENGAGEMENTS.map(() => false))
watch(estimation, (e) => {
  if (e?.disponible && !plafond.value) plafond.value = String(Math.ceil(e.pire_cas_usd + e.depense_usd))
}, { immediate: true })
const annonce = ref(route.query.cree ? 'Brouillon créé.' : '')
const alerte = ref('')
const titre = useTemplateRef<HTMLElement>('titre')
const zoneAlerte = useTemplateRef<HTMLElement>('zoneAlerte')
// Le paramètre est retiré après l'annonce : un rechargement ne la répète pas.
onMounted(() => {
  if (!route.query.cree) return
  titre.value?.focus()
  router.replace({ query: {} })
})

async function echec(e: unknown) {
  const err = e as { statusCode?: number; data?: { message?: string } }
  alerte.value = err.data?.message ?? 'Une erreur est survenue.'
  // Une règle a pu changer entre-temps (règles figées, blocage) : la page se remet à jour.
  if (err.statusCode === 409) await Promise.all([refresh(), relireEstimation()])
  await nextTick()
  zoneAlerte.value?.focus()
}

async function enregistrer(corps: Record<string, unknown>) {
  occupe.value = true
  annonce.value = ''
  alerte.value = ''
  try {
    await $fetch(`/api/boss/${encodeURIComponent(slug)}`, { method: 'PATCH', body: corps })
    await refresh()
    annonce.value = 'Campagne enregistrée.'
  } catch (e) {
    await echec(e)
  } finally {
    occupe.value = false
  }
}

async function ouvrir() {
  if (occupe.value || !confirm('Ouvrir la campagne ? Elle devient visible et ne revient plus en brouillon.')) return
  occupe.value = true
  annonce.value = ''
  alerte.value = ''
  try {
    await $fetch(`/api/boss/${encodeURIComponent(slug)}/ouverture`, { method: 'POST', body: {} })
    await refresh()
    annonce.value = 'Campagne ouverte.'
    // Le bouton a disparu : le focus revient au titre, l'annonce est lue par la zone role="status".
    await nextTick()
    titre.value?.focus()
  } catch (e) {
    await echec(e)
  } finally {
    occupe.value = false
  }
}

async function lancer() {
  // aria-disabled plutôt que disabled : le bouton garde le focus pendant l'envoi.
  if (occupe.value) return
  occupe.value = true
  annonce.value = ''
  alerte.value = ''
  try {
    const r = await $fetch<{ cle_fin: string }>(`/api/boss/${encodeURIComponent(slug)}/lancement`, {
      method: 'POST', body: { plafond_usd: Number(plafond.value), cle: cle.value.trim(), engagements: engagements.value, version: ENGAGEMENTS_VERSION },
    })
    cle.value = ''
    plafond.value = ''
    engagements.value = ENGAGEMENTS.map(() => false)
    await refresh()
    annonce.value = `Délibération lancée. Clé …${r.cle_fin}.`
    // Le formulaire a disparu : le focus revient au titre, l'annonce est lue par la zone role="status".
    await nextTick()
    titre.value?.focus()
  } catch (e) {
    await echec(e)
  } finally {
    occupe.value = false
  }
}

// Fin de la délibération (story 4.6) : en délibération sans clé, le Boss termine sans relancer ; la base revérifie tout.
async function terminer() {
  if (occupe.value || !confirm('Terminer la délibération ? Un dépôt dont un audit a échoué n\'aura pas de score. Tu ne pourras plus relancer.')) return
  occupe.value = true
  annonce.value = ''
  alerte.value = ''
  try {
    await $fetch(`/api/boss/${encodeURIComponent(slug)}/fin`, { method: 'POST', body: {} })
    await refresh()
    annonce.value = 'Délibération terminée. Un dépôt dont un audit a échoué n\'a pas de score.'
    // Le bloc a disparu : le focus revient au titre, l'annonce est lue par la zone role="status".
    await nextTick()
    titre.value?.focus()
  } catch (e) {
    await echec(e)
  } finally {
    occupe.value = false
  }
}

// Publication (story 5.5) : en prête, les deux Boss publient ; le Boss juge doit avoir verrouillé ses votes. Irréversible : les candidats
// lisent alors leur entretien et leur rapport, et le classement s'ouvre. La base revérifie tout ; le site envoie l'e-mail de résultats.
async function publier() {
  if (occupe.value || !confirm('Publier les résultats ? Chaque candidat reçoit un e-mail et lit son entretien et son rapport, le classement s\'ouvre. Tu ne pourras plus revenir en arrière.')) return
  occupe.value = true
  annonce.value = ''
  alerte.value = ''
  try {
    await $fetch(`/api/boss/${encodeURIComponent(slug)}/publication`, { method: 'POST', body: {} })
    await refresh()
    annonce.value = 'Résultats publiés.'
    await nextTick()
    titre.value?.focus()
  } catch (e) {
    await echec(e)
  } finally {
    occupe.value = false
  }
}

// Écran « le jury délibère » (story 4.7) : en délibération avec une clé rangée, la page déclenche le jury et lit la progression à
// l'ouverture et au bouton Actualiser ; le serveur n'appelle le jury qu'une fois par minute au plus par campagne. Sans clé, l'écran
// de fin et de relance (story 4.6) reste seul. Un refus 409 (campagne passée à prete entre-temps) relit la page.
const suivi = computed(() => data.value?.statut === 'deliberation' && !!data.value.cle_fin)
const progression = ref<Progression | null>(null)
const actualisation = ref(false)
const annonceSuivi = ref('')
// L'appel d'ouverture a échoué sans progression : la page le dit, plutôt que « Lecture… » sans fin.
const progressionIndisponible = ref(false)
const ANNONCES_JURY: Record<string, string> = {
  lance: 'Progression à jour. Le jury est relancé.',
  deja_en_cours: 'Progression à jour. Le jury travaille déjà.',
  attente: 'Progression à jour. Le jury a été relancé il y a moins d\'une minute.',
}
// Campagne passée à prete : pas d'erreur, l'écran « terminée » remplace le bouton ; l'annonce est lue et le focus revient au titre.
// Relecture de la campagne après une actualisation : un échec garde l'écran affiché (refresh() remettrait data à vide et
// afficherait l'erreur pleine page pour une simple coupure).
// Une lecture partie avant un vote enregistré ne réaffiche pas l'ancienne note : votesEnregistres change, sa réponse est ignorée.
let votesEnregistres = 0
const relire = () => {
  const avant = votesEnregistres
  return $fetch<CampagneBoss>(`/api/boss/${encodeURIComponent(slug)}`).then((c) => { if (avant === votesEnregistres) data.value = c }, () => {})
}
function finAnnoncee() {
  if (data.value?.statut !== 'prete') return false
  alerte.value = ''
  annonce.value = 'La délibération est terminée.'
  nextTick(() => titre.value?.focus())
  return true
}
async function actualiser(silencieux = false) {
  // aria-disabled plutôt que disabled : le bouton garde le focus pendant l'envoi ; un clic pendant un appel en cours le dit.
  if (actualisation.value) {
    if (!silencieux) annonceSuivi.value = 'Actualisation en cours…'
    return
  }
  actualisation.value = true
  // Vidée puis remplie : un second clic redit l'annonce. Une erreur d'un essai précédent disparaît.
  annonceSuivi.value = ''
  alerte.value = ''
  try {
    const r = await $fetch<{ etat: string; progression: Progression }>(`/api/boss/${encodeURIComponent(slug)}/actualisation`, { method: 'POST', body: {} })
    progression.value = r.progression
    progressionIndisponible.value = false
    // Le jury a pu finir pendant l'appel : la campagne est relue (ce qui envoie aussi l'e-mail de fin), et l'écran « terminée » se
    // voit dès ce clic ou dès l'ouverture. À l'ouverture, sans annonce.
    await relire()
    if (silencieux) return
    if (!finAnnoncee()) annonceSuivi.value = ANNONCES_JURY[r.etat] ?? 'Progression à jour. Le jury n\'a pas pu être relancé : réessaie dans une minute.'
  } catch (e) {
    if (!progression.value) progressionIndisponible.value = true
    // 409 : la campagne a pu passer à prete ; relue d'abord, la fin s'annonce sans erreur.
    if ((e as { statusCode?: number }).statusCode === 409) await relire()
    if (!finAnnoncee()) await echec(e)
  } finally {
    actualisation.value = false
  }
}
onMounted(() => watch(suivi, (oui) => { if (oui) actualiser(true) }, { immediate: true }))

// Archives filtrées (story 5.1, AD-9) : en délibération ou prête, le Boss juge lit les alertes de chaque dépôt (texte seulement)
// et demande un lien signé de 60 s, ouvert aussitôt (téléchargement : la page reste). Chaque demande est journalisée par le serveur.
const depotsJuge = computed(() => data.value?.role_boss === 'juge' ? data.value.depots : [])
const telechargement = ref('')
const annonceArchive = ref('')
async function telecharger(depot: string, pseudo: string) {
  // aria-disabled plutôt que disabled : le bouton garde le focus pendant l'appel.
  if (telechargement.value) {
    annonceArchive.value = 'Téléchargement en cours…'
    return
  }
  telechargement.value = depot
  annonceArchive.value = ''
  alerte.value = ''
  try {
    const { url } = await $fetch<{ url: string }>(`/api/boss/${encodeURIComponent(slug)}/archives/${depot}`)
    window.location.assign(url)
    annonceArchive.value = `Lien de téléchargement prêt : ${pseudo}.`
  } catch (e) {
    // 404 : la campagne a pu changer (bloquée, échue, étape, compte suspendu) ; la page se relit pour ne plus proposer le bouton
    // (relire : un échec de lecture garde la page affichée).
    if ((e as { statusCode?: number }).statusCode === 404) await relire()
    await echec(e)
  } finally {
    telechargement.value = ''
  }
}

// Votes du Boss juge (story 5.2, AD-9) : en délibération ou prête, il note chaque dépôt sur 10 sans voir les notes des agents ;
// une fois la délibération terminée, il verrouille ses votes et lit alors notes, verdicts et répliques du jury. La base revérifie tout.
const votesVerrouilles = computed(() => depotsJuge.value.some((d) => d.votes_verrouilles))
// Dépôts notés par le jury sans vote : verrouiller_votes les refuse.
const votesManquants = computed(() => depotsJuge.value.filter((d) => d.note_jury && d.note_boss === null).length)
// verrouiller_votes exige aussi un vote au moins : sans dépôt noté, le vote sur un dépôt sans score n'est plus facultatif.
const unDepotNote = computed(() => depotsJuge.value.some((d) => d.note_jury))
const aucunVote = computed(() => depotsJuge.value.every((d) => d.note_boss === null))
// Agents dans l'ordre de l'accueil (Sudo, Refacto, Lint, Pitch), celui de NOM_JURE ; la base les rend par ordre alphabétique.
const ORDRE_JURES = Object.keys(NOM_JURE)
const juryOrdonne = <T extends { jure: string }>(jury: T[]) => [...jury].sort((a, b) => ORDRE_JURES.indexOf(a.jure) - ORDRE_JURES.indexOf(b.jure))
// Saisies par participation, remplies des votes rangés à la première lecture ; une relecture n'écrase pas une saisie en cours.
const saisies = ref<Record<string, { note: string | number; commentaire: string }>>({})
watch(depotsJuge, (liste) => {
  for (const d of liste) saisies.value[d.participation_id] ??= { note: d.note_boss ?? '', commentaire: d.commentaire_boss ?? '' }
}, { immediate: true })
const vote = ref('')
const annonceVote = ref('')
async function voter(d: DepotBoss) {
  // aria-disabled plutôt que disabled : le bouton garde le focus pendant l'appel.
  if (vote.value) {
    annonceVote.value = 'Enregistrement en cours…'
    return
  }
  const saisie = saisies.value[d.participation_id]!
  const envoye = saisie.commentaire
  vote.value = d.participation_id
  annonceVote.value = ''
  alerte.value = ''
  try {
    const r = await $fetch<{ note: number; commentaire: string | null }>(`/api/boss/${encodeURIComponent(slug)}/votes/${d.participation_id}`, {
      method: 'PUT', body: { note: saisie.note === '' ? null : Number(saisie.note), commentaire: envoye },
    })
    // data de useFetch n'est pas profonde (Nuxt 4) : modifier d ne redessinerait rien, data.value est remplacée.
    votesEnregistres++
    if (data.value) data.value = { ...data.value, depots: data.value.depots.map((x) => x.participation_id === d.participation_id ? { ...x, note_boss: r.note, commentaire_boss: r.commentaire } : x) }
    // Un commentaire retapé pendant l'envoi reste tel quel ; sinon, il prend la forme rangée (espaces de bord retirés).
    if (saisie.commentaire === envoye) saisie.commentaire = r.commentaire ?? ''
    annonceVote.value = `Vote enregistré : ${d.pseudo ?? 'compte supprimé'}, ${r.note}/10.`
  } catch (e) {
    // 404 : la campagne a pu changer (étape, compte, dépôt) ; la page se relit pour ne plus proposer le formulaire.
    if ((e as { statusCode?: number }).statusCode === 404) await relire()
    await echec(e)
  } finally {
    vote.value = ''
  }
}
async function verrouiller() {
  if (occupe.value || !confirm('Verrouiller tes votes ? Ils ne changeront plus.')) return
  occupe.value = true
  annonce.value = ''
  annonceVote.value = ''
  alerte.value = ''
  try {
    await $fetch(`/api/boss/${encodeURIComponent(slug)}/votes/verrouillage`, { method: 'POST', body: {} })
    await refresh()
    annonce.value = 'Votes verrouillés. Les notes, verdicts et répliques du jury sont lisibles sous chaque dépôt.'
    // Le bloc a disparu : le focus revient au titre, l'annonce est lue par la zone role="status".
    await nextTick()
    titre.value?.focus()
  } catch (e) {
    await echec(e)
  } finally {
    occupe.value = false
  }
}

// Répliques (story 5.3) : en prête, le Boss joueur et le Boss juge verrouillé relisent celles des agents et masquent ou démasquent
// chacune ; ni note ni régénération. La base revérifie tout (regler_replique).
const depotsRepliques = computed(() => (data.value?.depots ?? []).filter((d) => d.repliques?.length))
const annonceReplique = ref('')
const reglage = ref('')
async function regler(d: DepotBoss, r: Replique) {
  if (reglage.value) return
  reglage.value = r.audit
  annonceReplique.value = ''
  alerte.value = ''
  try {
    const { masquee } = await $fetch<{ masquee: boolean }>(`/api/boss/${encodeURIComponent(slug)}/repliques/${r.audit}`, { method: 'POST', body: { masquee: !r.masquee } })
    // data de useFetch n'est pas profonde (Nuxt 4) : data.value est remplacée.
    if (data.value) data.value = { ...data.value, depots: data.value.depots.map((x) => x.depot_id === d.depot_id ? { ...x, repliques: x.repliques!.map((y) => y.audit === r.audit ? { ...y, masquee } : y) } : x) }
    annonceReplique.value = `Réplique de ${NOM_JURE[r.jure] ?? r.jure} (${d.pseudo ?? 'compte supprimé'}) ${masquee ? 'masquée' : 'démasquée'}.`
  } catch (e) {
    if ((e as { statusCode?: number }).statusCode === 404) await relire()
    await echec(e)
  } finally {
    reglage.value = ''
  }
}

// Classement (story 5.4) : lu de la vue classement, que la base ouvre au Boss juge après le verrouillage. Le Boss juge départage une
// égalité ou disqualifie une manipulation relevée, avec une justification publique. La base revérifie tout (enregistrer_decision).
const classement = computed(() => [...(data.value?.classement ?? [])].sort((a, b) => (a.rang ?? 1e9) - (b.rang ?? 1e9) || (a.pseudo ?? '').localeCompare(b.pseudo ?? '')))
const LIBELLE_STATUT: Record<string, string> = { echec: 'audit en échec', non_note: 'non noté', disqualifie: 'disqualifié' }
const justifications = reactive<Record<string, string>>({})
const annonceDecision = ref('')
const decisionEnCours = ref('')
const titreClassement = useTemplateRef<HTMLElement>('titreClassement')
async function decider(l: LigneClassement, type: 'departage' | 'disqualification') {
  const cle = `${l.participation_id}-${type}`
  if (decisionEnCours.value) return
  decisionEnCours.value = cle
  annonceDecision.value = ''
  alerte.value = ''
  try {
    const envoyee = justifications[cle] ?? ''
    await $fetch(`/api/boss/${encodeURIComponent(slug)}/decisions`, { method: 'POST', body: { participation: l.participation_id, type, justification: envoyee } })
    justifications[cle] = ''
    await relire()
    // Le formulaire a disparu : le focus passe au titre du classement, l'annonce est lue par la zone role="status".
    await nextTick()
    titreClassement.value?.focus()
    annonceDecision.value = `${type === 'departage' ? 'Départage' : 'Disqualification'} de ${l.pseudo ?? 'compte supprimé'} enregistré.`
  } catch (e) {
    if ((e as { statusCode?: number }).statusCode === 404) await relire()
    await echec(e)
  } finally {
    decisionEnCours.value = ''
  }
}

// Lien d'invitation (story 2.4) : URL absolue à partir de l'origine de la requête, la même au rendu serveur et dans le navigateur.
const origine = useRequestURL().origin
const lien = computed(() => data.value?.jeton_invitation ? `${origine}/invitation/${data.value.jeton_invitation}` : '')
const annonceLien = ref('')
const titreLien = useTemplateRef<HTMLElement>('titreLien')

async function copier() {
  // Vidée puis remplie : un second clic redit l'annonce.
  annonceLien.value = ''
  await nextTick()
  try {
    await navigator.clipboard.writeText(lien.value)
    annonceLien.value = 'Lien copié.'
  } catch {
    annonceLien.value = 'La copie a échoué : sélectionne le lien et copie-le.'
  }
}

async function regenerer() {
  if (occupe.value || !confirm('Régénérer le lien ? L\'ancien n\'ouvrira plus rien.')) return
  occupe.value = true
  annonceLien.value = ''
  alerte.value = ''
  await nextTick()
  try {
    const r = await $fetch<{ jeton_invitation: string }>(`/api/boss/${encodeURIComponent(slug)}/invitation`, { method: 'POST', body: {} })
    // Le nouveau jeton vient de la réponse : pas de relecture qui pourrait échouer après une régénération réussie.
    data.value = { ...data.value!, jeton_invitation: r.jeton_invitation }
    annonceLien.value = 'Nouveau lien créé : l\'ancien n\'ouvre plus rien.'
    await nextTick()
    titreLien.value?.focus()
  } catch (e) {
    await echec(e)
  } finally {
    occupe.value = false
  }
}

async function supprimer() {
  // aria-disabled plutôt que disabled : le bouton garde le focus pendant l'envoi.
  if (occupe.value || !confirm('Supprimer ce brouillon ? Il disparaît pour de bon.')) return
  occupe.value = true
  annonce.value = ''
  alerte.value = ''
  try {
    await $fetch(`/api/boss/${encodeURIComponent(slug)}`, { method: 'DELETE', body: {} })
    await navigateTo('/boss?supprime=1')
  } catch (e) {
    await echec(e)
  } finally {
    occupe.value = false
  }
}
</script>

<template>
  <section class="section">
    <div class="wrap texte texte--etroit">
      <p v-if="error" role="alert" class="avis avis--erreur">La campagne ne peut pas être lue pour le moment.</p>
      <template v-else-if="data">
        <h1 ref="titre" tabindex="-1">{{ data.titre }}</h1>
        <p class="etat etat--console" :data-etat="data.statut">{{ STATUT_BOSS[data.statut] }}<template v-if="data.bloquee_le"> · bloquée</template></p>
        <p v-if="data.bloquee_le" class="avis avis--erreur">Motif de ybdn&nbsp;: {{ data.motif_blocage }}. Un recours&nbsp;? Écris à <a href="mailto:support@ybdn.io">support@ybdn.io</a>.</p>
        <p role="status" aria-live="polite">{{ annonce }}</p>
        <div ref="zoneAlerte" tabindex="-1">
          <p v-if="alerte" role="alert" class="avis avis--erreur">{{ alerte }}</p>
        </div>
        <p v-if="publiee" class="btns"><NuxtLink class="btn" :to="`/campagnes/${data.slug}`">Voir sa page publique</NuxtLink></p>
        <template v-if="lien">
          <h2 ref="titreLien" tabindex="-1">Lien d'invitation</h2>
          <p>Seuls ceux qui ont ce lien entrent dans la campagne.{{ data.statut === 'brouillon' ? ' Il y mène dès son ouverture.' : '' }}</p>
          <div class="champ"><label for="lien-invitation">Lien</label><input id="lien-invitation" type="text" readonly :value="lien"></div>
          <p class="btns"><button class="btn" type="button" @click="copier">Copier</button></p>
          <p role="status" aria-live="polite">{{ annonceLien }}</p>
          <template v-if="actif">
            <p>Le régénérer crée un nouveau lien&nbsp;: l'ancien n'ouvrira plus rien, les inscrits gardent leur accès.</p>
            <p class="btns"><button class="btn" type="button" :aria-disabled="occupe" @click="regenerer">Régénérer le lien</button></p>
          </template>
          <p v-else>Le lien ne se régénère plus&nbsp;: {{ !data.compte_actif ? 'ton compte n\'est pas actif.' : data.bloquee_le ? 'la campagne est bloquée.' : 'la date des résultats est passée.' }}</p>
        </template>
        <p v-if="data.role_boss === 'juge'">Tu juges cette campagne&nbsp;: ton vote compte pour 33&nbsp;% du score final.</p>
        <template v-if="data.statut === 'ouverte' || data.statut === 'deliberation'">
          <h2>{{ data.cle_fin ? 'Le jury délibère' : 'Délibération' }}</h2>
          <template v-if="data.cle_fin">
            <p>Ta clé …{{ data.cle_fin }} est rangée le temps des audits.</p>
            <ul v-if="progression">
              <li>Audits terminés&nbsp;: {{ progression.termines }}</li>
              <li>En cours&nbsp;: {{ progression.en_cours }}</li>
              <li v-if="progression.a_envoyer">À envoyer&nbsp;: {{ progression.a_envoyer }}</li>
              <li>En échec&nbsp;: {{ progression.echecs }}</li>
              <li>Coût cumulé&nbsp;: {{ dollars(progression.cout_usd) }}</li>
            </ul>
            <p v-else>{{ progressionIndisponible ? 'Progression indisponible.' : 'Lecture de la progression…' }}</p>
            <p class="btns"><button class="btn" type="button" :aria-disabled="actualisation" @click="actualiser()">Actualiser</button></p>
            <p role="status" aria-live="polite">{{ annonceSuivi }}</p>
          </template>
          <template v-else>
            <p v-if="estimation?.disponible">Au pire, la délibération te coûtera <strong>{{ dollars(estimation.pire_cas_usd) }}</strong> sur ta clé Anthropic&nbsp;: chaque juré sur chaque dépôt, prix des lots, sans aucune lecture de cache. En pratique, le cache la rend moins chère.<template v-if="estimation.depense_usd > 0"> Tes lancements précédents ont déjà coûté {{ dollars(estimation.depense_usd) }}, compté dans ton plafond.</template></p>
            <p v-else-if="estimation">{{ estimation.raison }}</p>
            <p v-else-if="etatEstimation === 'error'" class="avis avis--erreur">Le pire cas ne peut pas être calculé pour le moment.</p>
            <p v-else>Calcul du pire cas…</p>
            <form v-if="estimation?.disponible && data.compte_actif" @submit.prevent="lancer">
              <div class="champ">
                <label for="plafond">Plafond de dépense, en dollars</label>
                <input id="plafond" v-model="plafond" type="number" min="1" :max="PLAFOND_MAX_USD" step="any" required inputmode="decimal" aria-describedby="aide-plafond">
                <p id="aide-plafond">Les agents ne dépensent jamais au-delà&nbsp;: il couvre au moins le pire cas{{ estimation.depense_usd > 0 ? ' et ce qui est déjà dépensé' : '' }}. Tu peux le relever à une relance.</p>
              </div>
              <div class="champ">
                <label for="cle">Ta clé API Anthropic (Console)</label>
                <input id="cle" v-model="cle" type="password" autocomplete="off" spellcheck="false" required aria-describedby="aide-cle">
                <p id="aide-cle">Elle commence par sk-ant-. Elle est rangée chiffrée, et seuls ses 4 derniers caractères te sont montrés.</p>
              </div>
              <div v-for="(texte, i) in ENGAGEMENTS" :key="i" class="champ champ--case">
                <input :id="`engagement-${i}`" v-model="engagements[i]" type="checkbox" required>
                <label :for="`engagement-${i}`">{{ texte }}</label>
              </div>
              <p class="btns"><button class="btn btn--primary" type="submit" :aria-disabled="occupe">Lancer la délibération</button></p>
            </form>
          </template>
        </template>
        <template v-if="depotsJuge.length">
          <h2>Les dépôts à lire et à noter</h2>
          <p>Lis le code avant de voter. Chaque téléchargement est noté&nbsp;: qui, quoi, quand.</p>
          <p v-if="!votesVerrouilles">Tu notes chaque dépôt sur 10 sans voir les notes des agents. Une fois la délibération terminée, tu verrouilles tes votes&nbsp;: ils ne changent plus, et tu lis alors les notes, verdicts et répliques du jury.</p>
          <ul>
            <li v-for="d in depotsJuge" :key="d.depot_id">
              <h3 :id="`depot-${d.depot_id}`">{{ d.pseudo ?? 'Compte supprimé' }}</h3>
              <p v-if="d.alerte_manipulation"><strong>Alerte&nbsp;:</strong> une tentative de manipulation du jury a été relevée dans le code.</p>
              <template v-if="d.alertes_integrite?.length">
                <p><strong>Alertes d'intégrité&nbsp;:</strong></p>
                <ul>
                  <li v-for="(a, n) in d.alertes_integrite" :key="n" class="alerte">{{ a.type }}&nbsp;: {{ a.exemples.map((x) => x.ligne ? `${x.fichier}, ligne ${x.ligne}` : x.fichier).join(' ; ') }}{{ a.nb > a.exemples.length ? `, et ${a.nb - a.exemples.length} autre${a.nb - a.exemples.length > 1 ? 's' : ''}` : '' }}</li>
                </ul>
              </template>
              <p v-if="!d.alerte_manipulation && !d.alertes_integrite?.length">Aucune alerte.</p>
              <p v-if="!d.archive_disponible">Pas d'archive filtrée pour ce dépôt.</p>
              <p v-else-if="!actif">L'archive ne se télécharge plus&nbsp;: {{ !data.compte_actif ? 'ton compte n\'est pas actif.' : data.bloquee_le ? 'la campagne est bloquée.' : 'la date des résultats est passée.' }}</p>
              <p v-else class="btns">
                <button class="btn" type="button" :aria-disabled="!!telechargement" :aria-describedby="`depot-${d.depot_id} avertissement-${d.depot_id}`" @click="telecharger(d.depot_id, d.pseudo ?? 'compte supprimé')">Télécharger l'archive filtrée</button>
                <strong :id="`avertissement-${d.depot_id}`">N'exécute jamais ce code.</strong>
              </p>
              <h4>Ton vote</h4>
              <template v-if="d.votes_verrouilles || !actif">
                <p v-if="d.note_boss === null">Aucun vote{{ d.note_jury === false && data.statut === 'prete' ? '\u00a0: le jury n\'a pas noté ce dépôt.' : '.' }}</p>
                <template v-else>
                  <p><strong>{{ d.note_boss }}/10</strong>{{ d.votes_verrouilles ? ', verrouillé.' : '.' }}</p>
                  <p v-if="d.commentaire_boss" class="commentaire">{{ d.commentaire_boss }}</p>
                </template>
                <p v-if="!d.votes_verrouilles">Le vote ne se modifie plus&nbsp;: {{ !data.compte_actif ? 'ton compte n\'est pas actif.' : data.bloquee_le ? 'la campagne est bloquée.' : 'la date des résultats est passée.' }}</p>
              </template>
              <form v-else-if="saisies[d.participation_id]" class="form form--vote" @submit.prevent="voter(d)">
                <div class="champ">
                  <label :for="`note-${d.participation_id}`">Note sur 10</label>
                  <input :id="`note-${d.participation_id}`" v-model="saisies[d.participation_id]!.note" type="number" min="0" max="10" step="1" required inputmode="numeric" :aria-describedby="`aide-note-${d.participation_id} depot-${d.depot_id}`">
                  <p :id="`aide-note-${d.participation_id}`" class="champ__aide">{{ d.note_boss === null ? 'Pas encore de vote.' : `Vote enregistré\u00a0: ${d.note_boss}/10.` }}{{ d.note_jury === false && data.statut === 'prete' ? ` Le jury n'a pas noté ce dépôt (audit en échec ou dépôt trop gros)\u00a0: ${unDepotNote ? 'ton vote n\'est pas exigé.' : 'aucun dépôt n\'a de score, un vote au moins est exigé pour verrouiller.'}` : '' }}</p>
                </div>
                <div class="champ">
                  <label :for="`commentaire-${d.participation_id}`">Commentaire (facultatif)</label>
                  <textarea :id="`commentaire-${d.participation_id}`" v-model="saisies[d.participation_id]!.commentaire" rows="3" :aria-describedby="`aide-commentaire-${d.participation_id}`" />
                  <p :id="`aide-commentaire-${d.participation_id}`" class="champ__aide">1&nbsp;000 caractères au plus.</p>
                </div>
                <p class="btns"><button class="btn" type="submit" :aria-disabled="!!vote" :aria-describedby="`depot-${d.depot_id}`">Enregistrer mon vote</button></p>
              </form>
              <template v-if="d.jury">
                <h4>Le jury</h4>
                <p v-if="d.note_jury === false">Au moins un audit n'a pas abouti&nbsp;: ce dépôt n'a pas de score.</p>
                <ul v-if="d.jury.length">
                  <li v-for="a in juryOrdonne(d.jury)" :key="a.jure">
                    <p><strong>{{ NOM_JURE[a.jure] ?? a.jure }}</strong>&nbsp;: {{ VERDICT[a.verdict] ?? a.verdict }}</p>
                    <ul>
                      <li v-for="n in a.notes" :key="n.cle">{{ n.libelle }}&nbsp;: {{ n.note === null ? 'non calculée' : `${n.note}/10` }}</li>
                    </ul>
                  </li>
                </ul>
              </template>
            </li>
          </ul>
          <p role="status" aria-live="polite">{{ annonceArchive }}</p>
          <p role="status" aria-live="polite">{{ annonceVote }}</p>
          <template v-if="data.statut === 'prete' && actif && !votesVerrouilles">
            <h2>Verrouiller mes votes</h2>
            <p>Une fois verrouillés, tes votes ne changent plus, et tu lis les notes, verdicts et répliques des quatre agents.</p>
            <p v-if="votesManquants">Il te manque {{ votesManquants }} vote{{ votesManquants > 1 ? 's' : '' }} sur les dépôts notés par le jury.</p>
            <p v-else-if="aucunVote">Aucun vote pour l'instant&nbsp;: il en faut au moins un pour verrouiller.</p>
            <p class="btns"><button class="btn btn--primary" type="button" :aria-disabled="occupe" @click="verrouiller">Verrouiller mes votes</button></p>
          </template>
        </template>
        <template v-if="depotsRepliques.length && actif">
          <h2>Relire les répliques</h2>
          <p>Masque une réplique blessante&nbsp;: elle ne sera pas publiée. Les notes ne changent pas, et rien n'est régénéré.</p>
          <ul>
            <li v-for="d in depotsRepliques" :key="d.depot_id">
              <h3>{{ d.pseudo ?? 'Compte supprimé' }}</h3>
              <ul>
                <li v-for="r in juryOrdonne(d.repliques!)" :key="r.audit">
                  <p><strong>{{ NOM_JURE[r.jure] ?? r.jure }}</strong>{{ r.masquee ? '\u00a0: masquée.' : '\u00a0:' }}</p>
                  <blockquote class="replique">{{ r.replique }}</blockquote>
                  <p class="btns"><button class="btn" type="button" :aria-pressed="r.masquee" :aria-disabled="!!reglage" @click="regler(d, r)">{{ r.masquee ? 'Démasquer' : 'Masquer' }}<span class="sr-only"> la réplique de {{ NOM_JURE[r.jure] ?? r.jure }}, {{ d.pseudo ?? 'compte supprimé' }}</span></button></p>
                </li>
              </ul>
            </li>
          </ul>
          <p role="status" aria-live="polite">{{ annonceReplique }}</p>
        </template>
        <template v-if="classement.length">
          <h2 ref="titreClassement" tabindex="-1">Classement</h2>
          <p>Score final&nbsp;: {{ data.role_boss === 'juge' ? 'deux tiers du score des agents, un tiers ta note multipliée par 10' : 'le score des agents' }}. Ex æquo&nbsp;: rang partagé{{ data.role_boss === 'juge' ? ', sauf départage' : '' }}. Pas de podium sous trois dépôts classés.</p>
          <ol class="classement">
            <li v-for="l in classement" :key="l.participation_id">
              <h3 :id="`classe-${l.participation_id}`">{{ l.rang ? `${l.rang}. ` : '' }}{{ l.pseudo ?? 'Compte supprimé' }}{{ l.podium ? ' (podium)' : '' }}</h3>
              <p v-if="LIBELLE_STATUT[l.statut]"><strong>{{ LIBELLE_STATUT[l.statut] }}</strong></p>
              <p v-if="l.score !== null">Score {{ l.score }}/100 (agents&nbsp;: {{ l.score_agents }}/100)</p>
              <ul v-if="l.decisions.length">
                <li v-for="x in l.decisions" :key="x.type"><strong>{{ x.type === 'departage' ? 'Départagé' : 'Disqualifié' }}</strong>&nbsp;: {{ x.justification }}</li>
              </ul>
              <template v-if="data.role_boss === 'juge' && actif && data.statut === 'prete'">
                <form v-if="l.a_departager" class="form" @submit.prevent="decider(l, 'departage')">
                  <div class="champ">
                    <label :for="`departage-${l.participation_id}`">Départager (justification publique)</label>
                    <textarea :id="`departage-${l.participation_id}`" v-model="justifications[`${l.participation_id}-departage`]" rows="3" required :aria-describedby="`classe-${l.participation_id} aide-decision`" />
                  </div>
                  <p class="btns"><button class="btn" type="submit" :aria-disabled="!!decisionEnCours" :aria-describedby="`classe-${l.participation_id}`">Passer devant</button></p>
                </form>
                <form v-if="l.manipulation && !l.decisions.some((x) => x.type === 'disqualification')" class="form" @submit.prevent="decider(l, 'disqualification')">
                  <p><strong>Manipulation relevée</strong> dans ce dépôt.</p>
                  <div class="champ">
                    <label :for="`disqualification-${l.participation_id}`">Disqualifier (justification publique)</label>
                    <textarea :id="`disqualification-${l.participation_id}`" v-model="justifications[`${l.participation_id}-disqualification`]" rows="3" required :aria-describedby="`classe-${l.participation_id} aide-decision`" />
                  </div>
                  <p class="btns"><button class="btn btn--danger" type="submit" :aria-disabled="!!decisionEnCours" :aria-describedby="`classe-${l.participation_id}`">Disqualifier</button></p>
                </form>
              </template>
            </li>
          </ol>
          <p v-if="data.role_boss === 'juge' && actif" id="aide-decision" class="champ__aide">La justification sera publique, 1&nbsp;000 caractères au plus. Une décision ne se retire pas.</p>
          <p role="status" aria-live="polite">{{ annonceDecision }}</p>
        </template>
        <template v-if="data.statut === 'prete'">
          <h2>La délibération est terminée</h2>
          <p>Le jury a rendu ses audits&nbsp;: il reste à relire les répliques et à publier les résultats.</p>
          <p v-if="data.role_boss === 'juge' && !votesVerrouilles">Verrouille tes votes avant de publier.</p>
          <template v-else-if="actif">
            <p>La publication ne se défait pas&nbsp;: chaque candidat reçoit un e-mail et lit son entretien et son rapport, et le classement s'ouvre.</p>
            <p class="btns"><button class="btn btn--primary" type="button" :aria-disabled="occupe" @click="publier">Publier les résultats</button></p>
          </template>
        </template>
        <template v-else-if="data.statut === 'publiee' || data.statut === 'archivee'">
          <h2>Les résultats sont publiés</h2>
          <p>Publiés le {{ data.publiee_le ? dateParis(data.publiee_le) : '' }}. <NuxtLink :to="`/campagnes/${data.slug}`">Voir le classement public</NuxtLink>.<template v-if="data.statut === 'archivee'"> La campagne est archivée&nbsp;: le code des candidats est effacé, les résultats restent lisibles.</template></p>
        </template>
        <template v-else-if="data.statut === 'deliberation' && !data.cle_fin && data.compte_actif && !data.bloquee_le">
          <h2>Terminer la délibération</h2>
          <p>La clé est effacée{{ estimation?.disponible && data.lancements < 3 ? ` : tu peux relancer avec une nouvelle clé (lancements restants\u00a0: ${3 - data.lancements}), seuls les audits manquants ou en échec repartent` : '' }}. Termine&nbsp;: un dépôt dont un audit a échoué n'aura pas de score, il ne sera ni classé ni noté zéro.</p>
          <p class="btns"><button class="btn" type="button" :aria-disabled="occupe" @click="terminer">Terminer la délibération</button></p>
        </template>
        <template v-if="data.statut === 'brouillon' && actif">
          <h2>Ouvrir la campagne</h2>
          <template v-if="clotureAVenir">
            <p>{{ data.visibilite === 'publique' ? 'Elle apparaît sur l\'accueil et chacun peut lire ses règles.' : 'Elle reste hors de l\'accueil : seuls ses invités la verront.' }}</p>
            <p class="btns"><button class="btn btn--primary" type="button" :aria-disabled="occupe" @click="ouvrir">Ouvrir la campagne</button></p>
          </template>
          <p v-else>La clôture des dépôts est passée&nbsp;: règle de nouvelles dates pour l'ouvrir.</p>
        </template>
        <FormulaireCampagne v-if="reglable" :initial="data" :occupe="occupe" @envoyer="enregistrer" />
        <p v-else-if="!data.compte_actif">Ton compte n'est pas actif.</p>
        <p v-else>Les réglages ne se modifient plus&nbsp;: {{ data.bloquee_le ? 'la campagne est bloquée.' : echue ? 'la date des résultats est passée.' : 'les règles sont figées à cette étape.' }}</p>
        <p v-if="data.compte_actif && brouillonEchu(data)" class="btns"><NuxtLink class="btn btn--primary" to="/boss">Créer une nouvelle campagne</NuxtLink></p>
        <template v-if="data.statut === 'brouillon' && actif">
          <h2>Supprimer le brouillon</h2>
          <p>Tu changes d'avis&nbsp;? Le brouillon disparaît pour de bon.</p>
          <p class="btns"><button class="btn btn--danger" type="button" :aria-disabled="occupe" @click="supprimer">Supprimer le brouillon</button></p>
        </template>
      </template>
    </div>
  </section>
</template>
