<script setup lang="ts">
useHead({ title: 'Signalements' })

type Signalement = { id: string; titre: string; theme: string; brief: string; lien: string; motif: string; etat: string; decision: string | null; cree_le: string; traite_le: string | null }

// Le serveur (server/middleware/admin.ts) répond 404 à tout autre compte : la navigation côté client affiche aussi le 404.
const { data, error, refresh } = await useFetch<Signalement[]>('/api/admin/signalements')
if (error.value?.statusCode === 404) throw createError({ statusCode: 404, statusMessage: 'Page introuvable', fatal: true })

// Un seul signalement traité à la fois, avec sa décision (story 7.1) : la ligne choisie ouvre le formulaire dessous.
const cible = ref<Signalement | null>(null)
const decision = ref('')
const occupe = ref(false)
const annonce = ref('')
const alerte = ref('')
const choisir = (s: Signalement) => { cible.value = s; decision.value = ''; annonce.value = ''; alerte.value = '' }

async function traiter() {
  // aria-disabled plutôt que disabled : le bouton garde le focus pendant l'envoi.
  if (occupe.value || !cible.value) return
  annonce.value = ''
  alerte.value = ''
  occupe.value = true
  const s = cible.value
  try {
    const r = await $fetch<{ prevenu: boolean }>('/api/admin/signalements', { method: 'POST', body: { signalement: s.id, decision: decision.value } })
    annonce.value = `Signalement sur ${s.titre} traité, ${r.prevenu ? 'e-mail envoyé' : 'e-mail non envoyé'}.`
    cible.value = null
    await refresh()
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
      <h1>Signalements</h1>
      <p><NuxtLink to="/admin">Mode d'accès</NuxtLink> · <NuxtLink to="/admin/utilisateurs">Utilisateurs</NuxtLink> · <NuxtLink to="/admin/campagnes">Campagnes</NuxtLink></p>
      <p v-if="error" role="alert" class="avis avis--erreur">Les signalements ne peuvent pas être lus pour le moment.</p>
      <template v-else-if="data">
        <div class="tbl" role="region" tabindex="0" aria-label="Tableau : signalements">
          <table>
            <thead>
              <tr><th scope="col">Date</th><th scope="col">Campagne</th><th scope="col">Motif</th><th scope="col">État</th><th scope="col">Traitement</th></tr>
            </thead>
            <tbody>
              <tr v-for="s in data" :key="s.id">
                <td>{{ dateParis(s.cree_le) }}</td>
                <td><NuxtLink :to="s.lien">{{ s.titre }}</NuxtLink><br>{{ s.theme }}<br>{{ s.brief }}</td>
                <td>{{ s.motif }}</td>
                <td>{{ s.etat === 'ouvert' ? 'Ouvert' : `Traité : ${s.decision}` }}</td>
                <td><button v-if="s.etat === 'ouvert'" class="btn" type="button" :aria-label="`Traiter le signalement sur ${s.titre}`" @click="choisir(s)">Traiter</button></td>
              </tr>
            </tbody>
          </table>
        </div>
        <p v-if="!data.length">Aucun signalement.</p>
        <form v-if="cible" class="form" @submit.prevent="traiter">
          <h2>Traiter le signalement sur {{ cible.titre }}</h2>
          <div class="champ">
            <label for="decision">Décision, envoyée à l'auteur</label>
            <textarea id="decision" v-model="decision" rows="3" maxlength="500" required aria-describedby="decision-aide" />
            <p id="decision-aide" class="champ__aide">Ce texte figure dans l'e-mail « suite d'un signalement ». Pour bloquer la campagne, passe par Campagnes.</p>
          </div>
          <p class="btns">
            <button class="btn btn--primary" type="submit" :aria-disabled="occupe">{{ occupe ? 'Envoi…' : 'Traiter le signalement' }}</button>
            <button class="btn" type="button" @click="cible = null">Annuler</button>
          </p>
        </form>
        <p role="status" aria-live="polite">{{ annonce }}</p>
        <p v-if="alerte" role="alert" class="avis avis--erreur">{{ alerte }}</p>
      </template>
    </div>
  </section>
</template>
