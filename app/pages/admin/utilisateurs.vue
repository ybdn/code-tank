<script setup lang="ts">
useHead({ title: 'Utilisateurs' })

type Compte = { id: string; pseudo: string; email: string; etat: string; cree_le: string; derniere_connexion: string | null }
const ETATS: Record<string, string> = { en_attente: 'En attente', actif: 'Actif', suspendu: 'Suspendu' }
const date = (d: string | null) => d ? new Date(d).toLocaleDateString('fr-FR', { timeZone: 'Europe/Paris', dateStyle: 'medium' }) : 'jamais'

const etat = ref('')
const q = ref('')
const query = computed(() => ({ etat: etat.value || undefined, q: q.value.trim() || undefined }))
// Le serveur (server/middleware/admin.ts) répond 404 à tout autre compte : la navigation côté client affiche aussi le 404.
const { data, error, refresh } = await useFetch<Compte[]>('/api/admin/utilisateurs', { query })
if (error.value?.statusCode === 404) throw createError({ statusCode: 404, statusMessage: 'Page introuvable', fatal: true })

// La sélection ne garde que des comptes encore à l'écran et en attente ; faire_entrer en accepte 50 au plus.
const MAX = 50
const choisis = ref<string[]>([])
const entrables = computed(() => (data.value ?? []).filter((c) => c.etat === 'en_attente').map((c) => c.id))
watch(data, () => { choisis.value = choisis.value.filter((id) => entrables.value.includes(id)) })
const toutChoisi = computed(() => entrables.value.length > 0 && choisis.value.length === Math.min(entrables.value.length, MAX))
const basculer = () => { choisis.value = toutChoisi.value ? [] : entrables.value.slice(0, MAX) }

const motif = ref('')
const occupe = ref(false)
const annonce = ref('')
const alerte = ref('')

async function faireEntrer() {
  // aria-disabled plutôt que disabled : le bouton garde le focus pendant l'envoi.
  if (occupe.value || !choisis.value.length) return
  annonce.value = ''
  alerte.value = ''
  occupe.value = true
  try {
    const r = await $fetch<{ entres: number; prevenus: number }>('/api/admin/entrees', { method: 'POST', body: { comptes: choisis.value, motif: motif.value } })
    annonce.value = `${r.entres} compte(s) entré(s), ${r.prevenus} e-mail(s) envoyé(s).`
    motif.value = ''
    choisis.value = []
    await refresh()
  } catch (e) {
    alerte.value = (e as { data?: { message?: string } }).data?.message ?? 'Une erreur est survenue.'
  } finally {
    occupe.value = false
  }
}

// Suspension ou rétablissement d'un seul compte à la fois, avec son motif (story 7.3) : la ligne choisie ouvre le formulaire dessous.
const cible = ref<{ compte: Compte; action: 'suspendre' | 'retablir' } | null>(null)
const motifCompte = ref('')
// Focus : le formulaire s'ouvre sous un tableau de 200 lignes, puis disparaît avec le bouton focalisé ; le titre de la page reprend le focus.
const titrePage = ref<HTMLElement | null>(null)
const titreForm = ref<HTMLElement | null>(null)
const choisir = async (compte: Compte, action: 'suspendre' | 'retablir') => {
  if (occupe.value) return
  cible.value = { compte, action }; motifCompte.value = ''; annonce.value = ''; alerte.value = ''
  await nextTick()
  titreForm.value?.focus()
}
const fermer = async () => { cible.value = null; await nextTick(); titrePage.value?.focus() }

async function modererCompte() {
  if (occupe.value || !cible.value) return
  annonce.value = ''
  alerte.value = ''
  occupe.value = true
  const { compte, action } = cible.value
  try {
    const r = await $fetch<{ prevenu: boolean }>('/api/admin/comptes', { method: 'POST', body: { compte: compte.id, motif: motifCompte.value, action } })
    annonce.value = `${compte.pseudo} : compte ${action === 'suspendre' ? 'suspendu' : 'rétabli'}, ${r.prevenu ? 'e-mail envoyé' : 'e-mail non envoyé'}.`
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
      <h1 ref="titrePage" tabindex="-1">Utilisateurs</h1>
      <p><NuxtLink to="/admin">Mode d'accès</NuxtLink> · <NuxtLink to="/admin/campagnes">Campagnes</NuxtLink> · <NuxtLink to="/admin/signalements">Signalements</NuxtLink></p>
      <form class="form" role="search" @submit.prevent>
        <div class="champ">
          <label for="filtre-etat">État</label>
          <select id="filtre-etat" v-model="etat">
            <option value="">Tous</option>
            <option v-for="(libelle, valeur) in ETATS" :key="valeur" :value="valeur">{{ libelle }}</option>
          </select>
        </div>
        <div class="champ">
          <label for="filtre-q">Pseudo ou e-mail</label>
          <input id="filtre-q" v-model="q" type="search" maxlength="100" autocomplete="off">
        </div>
      </form>
      <p v-if="error" role="alert" class="avis avis--erreur">Les comptes ne peuvent pas être lus pour le moment.</p>
      <template v-else-if="data">
        <form class="form" @submit.prevent="faireEntrer">
          <div class="tbl" role="region" tabindex="0" aria-label="Tableau : comptes">
            <table>
              <thead>
                <tr>
                  <th scope="col">
                    <input type="checkbox" :checked="toutChoisi" :disabled="!entrables.length" aria-label="Choisir les comptes en attente affichés (50 au plus)" @change="basculer">
                  </th>
                  <th scope="col">Pseudo</th><th scope="col">E-mail</th><th scope="col">État</th><th scope="col">Créé le</th><th scope="col">Dernière connexion</th><th scope="col">Modération</th>
                </tr>
              </thead>
              <tbody>
                <tr v-for="c in data" :key="c.id">
                  <td><input v-if="c.etat === 'en_attente'" v-model="choisis" type="checkbox" :value="c.id" :disabled="choisis.length >= MAX && !choisis.includes(c.id)" :aria-label="`Choisir ${c.pseudo}`"></td>
                  <th scope="row">{{ c.pseudo }}</th>
                  <td>{{ c.email }}</td>
                  <td>{{ ETATS[c.etat] ?? c.etat }}</td>
                  <td>{{ date(c.cree_le) }}</td>
                  <td>{{ date(c.derniere_connexion) }}</td>
                  <td>
                    <button v-if="c.etat === 'actif'" class="btn" type="button" :aria-disabled="occupe" :aria-label="`Suspendre ${c.pseudo}`" @click="choisir(c, 'suspendre')">Suspendre</button>
                    <button v-else-if="c.etat === 'suspendu'" class="btn" type="button" :aria-disabled="occupe" :aria-label="`Rétablir ${c.pseudo}`" @click="choisir(c, 'retablir')">Rétablir</button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
          <p v-if="!data.length">Aucun compte ne correspond.</p>
          <p v-else-if="data.length >= 200" class="champ__aide">Les 200 premiers comptes seulement : affine le filtre ou la recherche.</p>
          <div class="champ">
            <label for="motif">Motif, envoyé aux comptes</label>
            <textarea id="motif" v-model="motif" rows="3" maxlength="500" required aria-describedby="motif-aide" />
            <p id="motif-aide" class="champ__aide">Ce texte figure dans l'e-mail « Tu es dans Code Tank ».</p>
          </div>
          <p class="btns">
            <button class="btn btn--primary" type="submit" :aria-disabled="occupe || !choisis.length">
              {{ occupe ? 'Envoi…' : `Faire entrer (${choisis.length})` }}
            </button>
          </p>
        </form>
        <form v-if="cible" class="form" @submit.prevent="modererCompte">
          <h2 ref="titreForm" tabindex="-1">{{ cible.action === 'suspendre' ? 'Suspendre' : 'Rétablir' }} {{ cible.compte.pseudo }}</h2>
          <div class="champ">
            <label for="motif-compte">Motif, envoyé au compte</label>
            <textarea id="motif-compte" v-model="motifCompte" rows="3" maxlength="500" required aria-describedby="motif-compte-aide" />
            <p id="motif-compte-aide" class="champ__aide">
              {{ cible.action === 'suspendre' ? 'Ce texte figure dans l\'e-mail de suspension, avec le recours support@ybdn.io. Ses campagnes non publiées expirent.' : 'Ce texte figure dans l\'e-mail de rétablissement. Une campagne expirée le reste.' }}
            </p>
          </div>
          <p class="btns">
            <button class="btn btn--primary" type="submit" :aria-disabled="occupe">{{ occupe ? 'Envoi…' : cible.action === 'suspendre' ? 'Suspendre le compte' : 'Rétablir le compte' }}</button>
            <button class="btn" type="button" @click="fermer">Annuler</button>
          </p>
        </form>
        <p role="status" aria-live="polite">{{ annonce }}</p>
        <p v-if="alerte" role="alert" class="avis avis--erreur">{{ alerte }}</p>
      </template>
    </div>
  </section>
</template>
