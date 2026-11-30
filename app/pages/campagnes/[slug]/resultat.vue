<script setup lang="ts">
// Résultats d'un candidat (story 5.5) : son entretien avec le jury, puis son rapport. L'API répond 404 à tout autre compte que le
// candidat (autre candidat, Boss, campagne non publiée) et 401 sans session : la page aussi.
const slug = useRoute().params.slug as string
const { data, error } = await useFetch<Resultat>(`/api/campagnes/${encodeURIComponent(slug)}/resultat`)
if (error.value?.statusCode === 404) throw createError({ statusCode: 404, statusMessage: 'Page introuvable', fatal: true })
useHead({ title: () => `Résultats · ${data.value?.entretien.titre ?? 'Campagne'}` })
const STATUT: Record<string, string> = { echec: 'Un audit du jury a échoué : ton dépôt n\'a ni score ni rang.', non_note: 'Ton dépôt n\'a pas été noté.', disqualifie: 'Ton dépôt a été disqualifié.' }
const lecture = (n: number | null) => (n === null ? 'non notée' : `${n}/10`)
</script>

<template>
  <section class="section">
    <div class="wrap texte texte--etroit">
      <template v-if="error?.statusCode === 401 && !data">
        <h1>Résultats</h1>
        <p>Connecte-toi avec GitHub pour lire ton entretien et ton rapport.</p>
        <p class="btns"><NuxtLink class="btn btn--primary" to="/compte">Me connecter</NuxtLink></p>
      </template>
      <p v-else-if="error && !data" role="alert" class="avis avis--erreur">Les résultats ne peuvent pas être lus pour le moment.</p>
      <template v-else-if="data">
        <h1>{{ data.entretien.titre }}</h1>
        <p class="etat etat--console">Tes résultats</p>
        <p><NuxtLink :to="`/campagnes/${slug}`">Voir le classement de la campagne</NuxtLink></p>

        <h2>Ton entretien</h2>
        <p v-if="STATUT[data.entretien.statut]"><strong>{{ STATUT[data.entretien.statut] }}</strong></p>
        <ul>
          <li v-for="j in data.entretien.jures" :key="j.jure">
            <h3>{{ NOM_JURE[j.jure] ?? j.jure }}&nbsp;: {{ VERDICT[j.verdict] ?? j.verdict }}</h3>
            <blockquote v-if="j.replique" class="replique">{{ j.replique }}</blockquote>
            <ul>
              <li v-for="n in j.notes" :key="n.cle">{{ n.libelle }}&nbsp;: {{ lecture(n.note) }}</li>
            </ul>
          </li>
        </ul>
        <template v-if="data.entretien.score !== null">
          <h3>Score final</h3>
          <p><strong>{{ data.entretien.score }}/100</strong>{{ data.entretien.rang ? `, rang ${data.entretien.rang}` : '' }}</p>
          <ul>
            <li>Score des agents&nbsp;: {{ data.entretien.score_agents }}/100</li>
            <template v-if="data.entretien.note_boss !== null">
              <li>Note du Boss juge&nbsp;: {{ data.entretien.note_boss }}/10</li>
              <li v-if="data.entretien.commentaire_boss">Commentaire du Boss&nbsp;: {{ data.entretien.commentaire_boss }}</li>
            </template>
          </ul>
        </template>
        <ul v-if="data.entretien.decisions.length">
          <li v-for="x in data.entretien.decisions" :key="x.type"><strong>{{ x.type === 'departage' ? 'Départagé' : 'Disqualifié' }}</strong>&nbsp;: {{ x.justification }}</li>
        </ul>
        <p v-if="data.entretien.demande">Ta demande au jury&nbsp;: {{ data.entretien.demande }}</p>

        <h2>Ton rapport</h2>
        <section v-for="j in data.rapport.jures" :key="j.jure" :aria-labelledby="`rapport-${j.jure}`">
          <h3 :id="`rapport-${j.jure}`">{{ NOM_JURE[j.jure] ?? j.jure }}</h3>
          <ul>
            <li v-for="c in j.criteres" :key="c.cle">
              <p><strong>{{ c.libelle }}</strong>&nbsp;: {{ lecture(c.note) }}</p>
              <p v-if="c.justification">{{ c.justification }}</p>
              <ul v-if="c.preuves.length">
                <li v-for="(p, i) in c.preuves" :key="i"><code>{{ p.fichier }}:{{ p.ligne }}</code>&nbsp;: {{ p.constat }}</li>
              </ul>
            </li>
          </ul>
          <template v-if="j.points_forts.length">
            <h4>Points forts</h4>
            <ul><li v-for="(t, i) in j.points_forts" :key="i">{{ t }}</li></ul>
          </template>
          <template v-if="j.a_ameliorer.length">
            <h4>Pistes d'amélioration</h4>
            <ul><li v-for="(t, i) in j.a_ameliorer" :key="i">{{ t }}</li></ul>
          </template>
        </section>
      </template>
    </div>
  </section>
</template>
