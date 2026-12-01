<script setup lang="ts">
useHead({ title: 'Campagnes' })

type Campagne = { id: string; slug: string; titre: string; statut: string; boss_pseudo: string; bloquee_le: string | null; motif_blocage: string | null }
const STATUTS: Record<string, string> = { brouillon: 'Brouillon', ouverte: 'Ouverte', deliberation: 'Délibération', prete: 'Prête', publiee: 'Publiée', archivee: 'Archivée', expiree: 'Expirée' }

const q = ref('')
const query = computed(() => ({ q: q.value.trim() || undefined }))
// Le serveur (server/middleware/admin.ts) répond 404 à tout autre compte : la navigation côté client affiche aussi le 404.
const { data, error, refresh } = await useFetch<Campagne[]>('/api/admin/campagnes', { query })
if (error.value?.statusCode === 404) throw createError({ statusCode: 404, statusMessage: 'Page introuvable', fatal: true })

// Blocage ou déblocage d'une seule campagne à la fois, avec son motif (story 7.4) : la ligne choisie ouvre le formulaire dessous.
const cible = ref<{ campagne: Campagne; action: 'bloquer' | 'debloquer' } | null>(null)
const motif = ref('')
const occupe = ref(false)
const annonce = ref('')
const alerte = ref('')
// Focus : le formulaire s'ouvre sous un tableau de 200 lignes, puis disparaît avec le bouton focalisé ; le titre de la page reprend le focus.
const titrePage = ref<HTMLElement | null>(null)
const titreForm = ref<HTMLElement | null>(null)
const choisir = async (campagne: Campagne, action: 'bloquer' | 'debloquer') => {
  if (occupe.value) return
  cible.value = { campagne, action }; motif.value = ''; annonce.value = ''; alerte.value = ''
  await nextTick()
  titreForm.value?.focus()
}
const fermer = async () => { cible.value = null; await nextTick(); titrePage.value?.focus() }

async function moderer() {
  // aria-disabled plutôt que disabled : le bouton garde le focus pendant l'envoi.
  if (occupe.value || !cible.value) return
  annonce.value = ''
  alerte.value = ''
  occupe.value = true
  const { campagne, action } = cible.value
  try {
    const r = await $fetch<{ prevenu: boolean }>('/api/admin/campagnes', { method: 'POST', body: { campagne: campagne.id, motif: motif.value, action } })
    annonce.value = `${campagne.titre} : campagne ${action === 'bloquer' ? 'bloquée' : 'débloquée'}, ${r.prevenu ? 'e-mail envoyé' : 'e-mail non envoyé'}.`
    await refresh()
    await fermer()
  } catch (e) {
    alerte.value = (e as { data?: { message?: string } }).data?.message ?? 'Une erreur est survenue.'
  } finally {
    occupe.value = false
  }
}
</script>

<template>
  <section class="section admin">
    <div class="wrap texte">
      <h1 ref="titrePage" tabindex="-1">Campagnes</h1>
      <p><NuxtLink to="/admin">Mode d'accès</NuxtLink> · <NuxtLink to="/admin/utilisateurs">Utilisateurs</NuxtLink> · <NuxtLink to="/admin/signalements">Signalements</NuxtLink></p>
      <form class="form" role="search" @submit.prevent>
        <div class="champ">
          <label for="filtre-q">Titre, adresse ou pseudo du Boss</label>
          <input id="filtre-q" v-model="q" type="search" maxlength="100" autocomplete="off">
        </div>
      </form>
      <p v-if="error" role="alert" class="avis avis--erreur">Les campagnes ne peuvent pas être lues pour le moment.</p>
      <template v-else-if="data">
        <div class="tbl" role="region" tabindex="0" aria-label="Tableau : campagnes">
          <table>
            <thead>
              <tr><th scope="col">Titre</th><th scope="col">Adresse</th><th scope="col">Statut</th><th scope="col">Boss</th><th scope="col">Blocage</th><th scope="col">Modération</th></tr>
            </thead>
            <tbody>
              <tr v-for="c in data" :key="c.id">
                <td>{{ c.titre }}</td>
                <td>{{ c.slug }}</td>
                <td>{{ STATUTS[c.statut] ?? c.statut }}</td>
                <td>{{ c.boss_pseudo }}</td>
                <td>{{ c.bloquee_le ? `Bloquée : ${c.motif_blocage}` : 'Non' }}</td>
                <td>
                  <button v-if="c.bloquee_le" class="btn" type="button" :aria-disabled="occupe" :aria-label="`Débloquer ${c.titre}`" @click="choisir(c, 'debloquer')">Débloquer</button>
                  <button v-else-if="c.statut !== 'expiree'" class="btn" type="button" :aria-disabled="occupe" :aria-label="`Bloquer ${c.titre}`" @click="choisir(c, 'bloquer')">Bloquer</button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <p v-if="!data.length">Aucune campagne.</p>
        <form v-if="cible" class="form" @submit.prevent="moderer">
          <h2 ref="titreForm" tabindex="-1">{{ cible.action === 'bloquer' ? 'Bloquer' : 'Débloquer' }} {{ cible.campagne.titre }}</h2>
          <div class="champ">
            <label for="motif">Motif, envoyé au Boss</label>
            <textarea id="motif" v-model="motif" rows="3" maxlength="500" required aria-describedby="motif-aide" />
            <p id="motif-aide" class="champ__aide">
              {{ cible.action === 'bloquer' ? 'Ce texte figure dans l\'e-mail de blocage, avec le recours support@ybdn.io, et sur la page de la campagne pour le Boss et les inscrits. La date des résultats continue de courir.' : 'Ce texte figure dans l\'e-mail de déblocage. Le Boss peut ensuite relancer ou terminer la délibération.' }}
            </p>
          </div>
          <p class="btns">
            <button class="btn btn--primary" type="submit" :aria-disabled="occupe">{{ occupe ? 'Envoi…' : cible.action === 'bloquer' ? 'Bloquer la campagne' : 'Débloquer la campagne' }}</button>
            <button class="btn" type="button" @click="fermer">Annuler</button>
          </p>
        </form>
        <p role="status" aria-live="polite">{{ annonce }}</p>
        <p v-if="alerte" role="alert" class="avis avis--erreur">{{ alerte }}</p>
      </template>
    </div>
  </section>
</template>
