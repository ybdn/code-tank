import { serverSupabaseClient } from '#supabase/server'

// Fait entrer des comptes de la liste d'attente (story 7.2) par faire_entrer, avec le JWT de l'admin : la fonction revérifie
// est_admin(), l'état des comptes et le motif, écrit la modération et réserve l'e-mail ; le site écrit ensuite aux comptes rendus.
// Corps { comptes: uuid[], motif }. La configuration d'envoi est vérifiée avant : manquante, personne n'entre sans être prévenu.
export default defineEventHandler(async (event) => {
  exigerJson(event)
  const corps = await readBody(event).catch(() => null)
  const comptes: unknown = corps?.comptes
  if (!Array.isArray(comptes) || !comptes.every((c) => typeof c === 'string' && UUID.test(c))) {
    throw createError({ statusCode: 400, message: 'Choisis les comptes à faire entrer.' })
  }
  const motif = texteRecu(corps?.motif).trim()
  exigerCourriel(useRuntimeConfig(event), 'E-mail d\'entrée : rien n\'est réservé,', 'L\'envoi des e-mails n\'est pas configuré : personne n\'est entré.')
  const { data, error } = await (await serverSupabaseClient(event)).rpc('faire_entrer', { p_comptes: comptes, p_motif: motif })
  if (error) erreurCampagne(error, 'Entrée de comptes :', 'Les comptes ne peuvent pas être entrés pour le moment.')
  const prevenus = await prevenirEntrees(event, (data as { email: string | null }[]).map((c) => c.email).filter((e): e is string => !!e), motif)
  return { entres: data.length, prevenus }
})
