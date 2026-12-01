// Résultats d'un candidat (story 5.5, SPECS § 8) : son entretien (vue mon_entretien) et son rapport (vue rapport), lus avec sa
// session. Les vues ne rendent que ses propres participations, campagne publiée : tout autre compte (autre candidat, Boss,
// campagne non publiée) n'a aucune ligne, donc 404 ; sans session, 401.
export default defineEventHandler(async (event) => {
  const slug = slugDeLaRoute(event)
  const { client } = await utilisateurVerifie(event)
  const [entretien, rapport] = await Promise.all([
    client.from('mon_entretien').select('*').eq('slug', slug).maybeSingle(),
    client.from('rapport').select('*').eq('slug', slug).maybeSingle(),
  ])
  if (entretien.error || rapport.error) erreurCampagne((entretien.error ?? rapport.error)!, 'Lecture des résultats :', 'Les résultats ne peuvent pas être lus pour le moment.')
  if (!entretien.data || !rapport.data) throw createError({ statusCode: 404, message: 'Résultats introuvables.' })
  return { entretien: entretien.data as unknown as Entretien, rapport: rapport.data as unknown as Rapport }
})
