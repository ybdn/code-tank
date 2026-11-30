-- Votes du Boss juge (story 5.2, SPECS § 7, AD-9) : droits de vote_boss, voter et verrouiller_votes, vote à l'aveugle (notes,
-- verdicts et répliques illisibles avant le verrouillage), verrouillage, par rôle (Boss juge, Boss joueur, candidat, autre
-- compte, visiteur, rôle de service).
-- Boss J (campagne J, juge), Boss K (campagne K, joueur), Boss L (campagne L, juge, sans dépôt noté), candidats C1, C2, C3,
-- autre compte A. J : d1 de C1 (noté : quatre audits terminés), d2 de C2 (un audit en échec : pas de score), d3 de C3 (noté),
-- participation f4 de A sans dépôt ; K : d5 de C1 ; L : d6 de C1 (aucun audit).
begin;
create extension if not exists pgtap with schema extensions;
select plan(70);

insert into auth.users (id, email)
select ('99000000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org'
from unnest(array['b1', 'b2', 'b3', 'c1', 'c2', 'c3', 'aa', 'ee', 'ad']) h;
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
select ('99000000-0000-4000-8000-0000000000' || h)::uuid, '99' || h, 'vote_' || h, now(), '2026-11-25', now(),
  case h when 'ee' then 'en_attente' else 'actif' end
from unnest(array['b1', 'b2', 'b3', 'c1', 'c2', 'c3', 'aa', 'ee', 'ad']) h;
update public.compte set role = 'admin' where id = '99000000-0000-4000-8000-0000000000ad';
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
select s, ('99000000-0000-4000-8000-0000000000' || b)::uuid, 'Titre ' || s, 'Thème', 'Brief', array['Go'], 'publique', r, 10,
  now() - interval '2 days', now() - interval '1 day', now() + interval '5 days'
from (values ('votej', 'b1', 'juge'), ('votek', 'b2', 'joueur'), ('votel', 'b3', 'juge')) v(s, b, r);
update public.campagne set statut = 'ouverte' where slug like 'vote%';
select set_config('t.' || substr(slug, 5), id::text, true) from public.campagne where slug like 'vote%';

insert into public.participation (id, campagne_id, compte_id, connaissance_envoi_le)
select ('99000000-0000-4000-8000-0000000000f' || n)::uuid, current_setting('t.' || c)::uuid,
  ('99000000-0000-4000-8000-0000000000' || h)::uuid, now()
from (values (1, 'j', 'c1'), (2, 'j', 'c2'), (3, 'j', 'c3'), (4, 'j', 'aa'), (5, 'k', 'c1'), (6, 'l', 'c1')) v(n, c, h);
insert into public.depot (id, participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, note_outillage,
  presentation, droit_declare_le)
select ('99000000-0000-4000-8000-0000000000d' || n)::uuid, ('99000000-0000-4000-8000-0000000000f' || n)::uuid,
  'aaaaaaaa-0000-4000-8000-00000000000' || n || '/bbbbbbbb-0000-4000-8000-000000000000/cccccccc-0000-4000-8000-000000000000.zip',
  repeat('a', 64), 1, 100, 6, 'Présentation', now()
from unnest(array[1, 2, 3, 5, 6]) n;
-- Audits terminés de d1, d2 (sauf pitch, en échec), d3 et d5 : note = poids / 5, preuves, points forts, pistes et détection.
insert into public.audit (depot_id, jure, statut, resultat)
select ('99000000-0000-4000-8000-0000000000d' || n)::uuid, j.jure,
  case when n = 2 and j.jure = 'pitch' then 'echec' else 'termine' end,
  case when not (n = 2 and j.jure = 'pitch') then jsonb_build_object(
    'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', poids / 5, 'justification', 'Justification',
      'preuves', '[{"fichier": "main.go", "ligne": 1, "constat": "Preuve"}]'::jsonb)) from public.critere where jure = j.jure and not calcule),
    'points_forts', '["Point fort"]'::jsonb, 'a_ameliorer', '["Piste"]'::jsonb,
    'manipulation_detectee', '{"detectee": false, "preuves": []}'::jsonb,
    'verdict', case when j.jure = 'sudo' then 'pas_convaincu' else 'convaincu' end, 'replique', 'Réplique de ' || j.jure) end
from unnest(array[1, 2, 3, 5]) n, (select distinct jure from public.critere) j;

-- Droits : vote_boss fermé à tous, rôle de service compris ; voter et verrouiller_votes, authenticated seul ; internes, personne.
select ok((select relrowsecurity from pg_class where oid = 'public.vote_boss'::regclass), 'vote_boss : RLS active');
select is_empty($$
  select r from unnest(array['anon', 'authenticated', 'service_role']) r
  where has_table_privilege(r, 'public.vote_boss', 'select,insert,update,delete,truncate,references,trigger')
$$, 'vote_boss : aucun droit pour anon, authenticated ni le rôle de service');
select is_empty($$select 1 from pg_policies where tablename = 'vote_boss'$$, 'vote_boss : aucune politique');
select is_empty($$
  select f, r from unnest(array['public.voter(uuid, uuid, integer, text)', 'public.verrouiller_votes(uuid)']) f,
    unnest(array['anon', 'service_role']) r where has_function_privilege(r, f, 'execute')
$$, 'anon et le rôle de service n''exécutent ni voter ni verrouiller_votes');
select ok(has_function_privilege('authenticated', 'public.voter(uuid, uuid, integer, text)', 'execute')
  and has_function_privilege('authenticated', 'public.verrouiller_votes(uuid)', 'execute'), 'authenticated exécute les deux');
select is_empty($$
  select f, r from unnest(array['public.depot_note(uuid)', 'public.votes_verrouilles(uuid)']) f,
    unnest(array['anon', 'authenticated', 'service_role']) r where has_function_privilege(r, f, 'execute')
$$, 'depot_note et votes_verrouilles : exécutables par aucun rôle');
select is_empty($$
  select 1 from information_schema.routine_privileges where grantee = 'PUBLIC'
    and routine_name in ('voter', 'verrouiller_votes', 'depot_note', 'votes_verrouilles')
$$, 'PUBLIC n''exécute aucune des quatre');

-- Campagne ouverte : pas de vote.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 7, null)$$,
  'P0001', 'Le vote est ouvert pendant la délibération seulement.', 'ouverte : le vote est refusé');
reset role;
update public.campagne set statut = 'deliberation' where slug like 'vote%';

-- Délibération : le Boss juge vote, revote ; la ligne est créée puis remplacée.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select is(public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 7, E'  Bien vu.\n '),
  '{"note": 7, "commentaire": "Bien vu."}'::jsonb, 'Boss juge : vote créé, commentaire sans espaces de bord');
select is(public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 8, '   '),
  '{"note": 8, "commentaire": null}'::jsonb, 'Boss juge : vote remplacé, commentaire vide effacé');
select is(public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f2', 0, null),
  '{"note": 0, "commentaire": null}'::jsonb, 'Boss juge : 0 est une note, même sur un dépôt sans score');
select is(public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f3', 10, repeat('é', 1000)) ->> 'note',
  '10', 'Boss juge : 10 et un commentaire de 1 000 caractères');
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 11, null)$$,
  'P0001', 'Note refusée : un entier de 0 à 10.', 'note 11 refusée');
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', -1, null)$$,
  'P0001', 'Note refusée : un entier de 0 à 10.', 'note -1 refusée');
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', null, null)$$,
  'P0001', 'Note refusée : un entier de 0 à 10.', 'note absente refusée');
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 5, repeat('a', 1001))$$,
  'P0001', 'Commentaire trop long : 1 000 caractères au plus.', 'commentaire de 1 001 caractères refusé');
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f4', 5, null)$$,
  'CT404', 'Dépôt introuvable.', 'participation sans dépôt : 404');
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f5', 5, null)$$,
  'CT404', 'Dépôt introuvable.', 'participation d''une autre campagne : 404');
select throws_ok($$select public.voter(current_setting('t.j')::uuid, gen_random_uuid(), 5, null)$$,
  'CT404', 'Dépôt introuvable.', 'participation inconnue : 404');
select throws_ok($$select public.voter(current_setting('t.k')::uuid, '99000000-0000-4000-8000-0000000000f5', 5, null)$$,
  'CT404', 'Campagne introuvable.', 'campagne d''un autre Boss : 404');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$,
  'P0001', 'Les votes se verrouillent une fois la délibération terminée.', 'délibération : pas de verrouillage');

-- Vote à l'aveugle : ses votes, oui ; les notes, verdicts et répliques du jury, non, même avec les audits terminés.
select results_eq($$select participation_id, note_jury, note_boss, commentaire_boss, votes_verrouilles, jury
    from public.depots_du_boss(current_setting('t.j')::uuid) order by participation_id$$,
  $$values ('99000000-0000-4000-8000-0000000000f1'::uuid, true, 8, null::text, false, null::jsonb),
    ('99000000-0000-4000-8000-0000000000f2'::uuid, false, 0, null::text, false, null::jsonb),
    ('99000000-0000-4000-8000-0000000000f3'::uuid, true, 10, repeat('é', 1000), false, null::jsonb)$$,
  'Boss juge avant le verrouillage : ses votes, les dépôts notés, aucun résultat du jury');
select throws_ok($$select * from public.audit$$, '42501', null, 'Boss juge : ne lit pas les audits');
select throws_ok($$select * from public.vote_boss$$, '42501', null, 'Boss juge : ne lit pas vote_boss directement');
select throws_ok($$insert into public.vote_boss (participation_id, note) values ('99000000-0000-4000-8000-0000000000f1', 9)$$,
  '42501', null, 'Boss juge : n''écrit pas vote_boss directement');
select throws_ok($$select public.depot_note('99000000-0000-4000-8000-0000000000d1')$$, '42501', null, 'Boss juge : depot_note refusée');
reset role;

-- Boss joueur : ni vote, ni verrouillage, ni résultat du jury.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select throws_ok($$select public.voter(current_setting('t.k')::uuid, '99000000-0000-4000-8000-0000000000f5', 5, null)$$,
  'P0001', 'Seul le Boss juge vote.', 'Boss joueur : voter refusée');
reset role;
update public.campagne set statut = 'prete' where slug = 'votek';
set local role authenticated;
select throws_ok($$select public.verrouiller_votes(current_setting('t.k')::uuid)$$,
  'P0001', 'Seul le Boss juge vote.', 'Boss joueur : verrouiller_votes refusée');
select results_eq($$select note_jury, note_boss, commentaire_boss, votes_verrouilles, jury from public.depots_du_boss(current_setting('t.k')::uuid)$$,
  $$values (null::boolean, null::integer, null::text, null::boolean, null::jsonb)$$, 'Boss joueur : ni vote ni résultat du jury');

-- Candidat (de J), autre compte inscrit à J, visiteur, rôle de service : rien.
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000c1","role":"authenticated"}', true);
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 10, null)$$,
  'CT404', 'Campagne introuvable.', 'candidat : 404, même pour son dépôt');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$, 'CT404', 'Campagne introuvable.', 'candidat : verrouillage 404');
select is_empty($$select * from public.depots_du_boss(current_setting('t.j')::uuid)$$, 'candidat : aucune ligne');
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 10, null)$$,
  'CT404', 'Campagne introuvable.', 'autre compte : 404');
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000ee","role":"authenticated"}', true);
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 10, null)$$,
  'CT404', 'Campagne introuvable.', 'compte en attente : voter 404');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$, 'CT404', 'Campagne introuvable.', 'compte en attente : verrouillage 404');
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000ad","role":"authenticated"}', true);
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 10, null)$$,
  'CT404', 'Campagne introuvable.', 'admin (pas Boss) : voter 404');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$, 'CT404', 'Campagne introuvable.', 'admin (pas Boss) : verrouillage 404');
select is_empty($$select * from public.depots_du_boss(current_setting('t.j')::uuid)$$, 'admin (pas Boss) : aucune ligne');
reset role;
set local role anon;
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 10, null)$$,
  '42501', null, 'visiteur : voter refusée');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$, '42501', null, 'visiteur : verrouiller_votes refusée');
select throws_ok($$select * from public.vote_boss$$, '42501', null, 'visiteur : ne lit pas vote_boss');
reset role;
set local role service_role;
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 10, null)$$,
  '42501', null, 'rôle de service : voter refusée');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$, '42501', null, 'rôle de service : verrouiller_votes refusée');
select throws_ok($$select * from public.vote_boss$$, '42501', null, 'rôle de service : ne lit pas vote_boss');
reset role;

-- Bloquée, échue, compte suspendu : ni vote ni verrouillage.
update public.campagne set statut = 'prete' where slug = 'votej';
update public.campagne set bloquee_le = now(), motif_blocage = 'Motif' where slug = 'votej';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 5, null)$$,
  'P0001', 'Cette campagne est bloquée ou échue : les votes ne changent plus.', 'bloquée : vote refusé');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$,
  'P0001', 'Cette campagne est bloquée ou échue : les votes ne changent plus.', 'bloquée : verrouillage refusé');
reset role;
update public.campagne set bloquee_le = null, motif_blocage = null where slug = 'votej';
update public.campagne set ouverture_inscriptions = now() - interval '3 days', cloture_depot = now() - interval '2 days',
  date_resultats = now() - interval '1 minute' where slug = 'votej';
set local role authenticated;
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 5, null)$$,
  'P0001', 'Cette campagne est bloquée ou échue : les votes ne changent plus.', 'échue : vote refusé');
reset role;
update public.campagne set ouverture_inscriptions = now() - interval '2 days', cloture_depot = now() - interval '1 day',
  date_resultats = now() + interval '5 days' where slug = 'votej';
update public.compte set etat = 'suspendu' where id = '99000000-0000-4000-8000-0000000000b1';
set local role authenticated;
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 5, null)$$,
  'P0001', 'Ton compte n''est pas actif.', 'compte suspendu : vote refusé');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$,
  'P0001', 'Ton compte n''est pas actif.', 'compte suspendu : verrouillage refusé');
reset role;
update public.compte set etat = 'en_attente' where id = '99000000-0000-4000-8000-0000000000b1';
set local role authenticated;
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 5, null)$$,
  'P0001', 'Ton compte n''est pas actif.', 'Boss juge en attente : vote refusé');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$,
  'P0001', 'Ton compte n''est pas actif.', 'Boss juge en attente : verrouillage refusé');
reset role;
update public.compte set etat = 'actif' where id = '99000000-0000-4000-8000-0000000000b1';

-- Verrouillage : un vote manquant sur un dépôt noté est refusé ; le dépôt sans score n'en exige pas.
delete from public.vote_boss where participation_id = '99000000-0000-4000-8000-0000000000f3';
set local role authenticated;
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$,
  'P0001', 'Il manque un vote : note chaque dépôt noté par le jury avant de verrouiller.', 'vote manquant : verrouillage refusé');
select is_empty($$select * from public.depots_du_boss(current_setting('t.j')::uuid) where votes_verrouilles or jury is not null$$,
  'refus : rien n''est verrouillé, le jury reste illisible');
select lives_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f3', 4, 'Correct.')$$,
  'prete : le Boss juge vote encore');
reset role;
delete from public.vote_boss where participation_id = '99000000-0000-4000-8000-0000000000f2';
set local role authenticated;
select ok(public.verrouiller_votes(current_setting('t.j')::uuid) <= now(), 'un vote par dépôt noté : verrouillé (d2, sans score, sans vote)');
reset role;
select is((select count(*)::integer from public.vote_boss v join public.participation p on p.id = v.participation_id
  where p.campagne_id = current_setting('t.j')::uuid and v.verrouille_le is not null), 2, 'tous ses votes sont gelés');

-- Après le verrouillage : plus de modification ; le jury se lit, sans preuves, justifications, points forts, pistes ni détection.
set local role authenticated;
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f1', 2, null)$$,
  'P0001', 'Tes votes sont verrouillés : ils ne changent plus.', 'verrouillé : vote modifié refusé');
select throws_ok($$select public.voter(current_setting('t.j')::uuid, '99000000-0000-4000-8000-0000000000f2', 2, null)$$,
  'P0001', 'Tes votes sont verrouillés : ils ne changent plus.', 'verrouillé : nouveau vote refusé');
select throws_ok($$select public.verrouiller_votes(current_setting('t.j')::uuid)$$,
  'P0001', 'Tes votes sont déjà verrouillés.', 'verrouillé : second verrouillage refusé');
select results_eq($$select participation_id, note_boss, votes_verrouilles from public.depots_du_boss(current_setting('t.j')::uuid) order by participation_id$$,
  $$values ('99000000-0000-4000-8000-0000000000f1'::uuid, 8, true), ('99000000-0000-4000-8000-0000000000f2'::uuid, null::integer, true),
    ('99000000-0000-4000-8000-0000000000f3'::uuid, 4, true)$$, 'votes inchangés et verrouillés');
select is((select jury from public.depots_du_boss(current_setting('t.j')::uuid) where depot_id = '99000000-0000-4000-8000-0000000000d1'),
  '[{"jure": "lint", "verdict": "convaincu", "replique": "Réplique de lint", "notes": [
      {"cle": "tests", "libelle": "Tests", "note": 3},
      {"cle": "outillage_doc", "libelle": "Outillage et doc : README, lint, CI, instructions de lancement", "note": 6}]},
    {"jure": "pitch", "verdict": "convaincu", "replique": "Réplique de pitch", "notes": [
      {"cle": "reponse_brief", "libelle": "Réponse au brief", "note": 3},
      {"cle": "originalite_finition", "libelle": "Originalité et finition", "note": 2}]},
    {"jure": "refacto", "verdict": "convaincu", "replique": "Réplique de refacto", "notes": [
      {"cle": "structure_decoupage", "libelle": "Structure et découpage", "note": 3},
      {"cle": "lisibilite_nommage", "libelle": "Lisibilité et nommage", "note": 2}]},
    {"jure": "sudo", "verdict": "pas_convaincu", "replique": "Réplique de sudo", "notes": [
      {"cle": "securite", "libelle": "Sécurité", "note": 3},
      {"cle": "erreurs_cas_limites", "libelle": "Gestion des erreurs et cas limites", "note": 2}]}]'::jsonb,
  'verrouillé : notes par critère (dont la note calculée), verdict et réplique de chaque agent, rien d''autre');
select is((select jsonb_agg(j ->> 'jure') from public.depots_du_boss(current_setting('t.j')::uuid) d, jsonb_array_elements(d.jury) j
  where d.depot_id = '99000000-0000-4000-8000-0000000000d2'), '["lint", "refacto", "sudo"]'::jsonb,
  'verrouillé : un audit en échec n''apparaît pas');
select is_empty($$select 1 from public.depots_du_boss(current_setting('t.j')::uuid) d where d.jury::text ~ 'Preuve|Justification|Point fort|Piste|preuves|manipulation'$$,
  'verrouillé : aucune preuve, justification, point fort, piste ni détection');
select throws_ok($$select * from public.audit$$, '42501', null, 'verrouillé : les audits restent illisibles en direct');
reset role;

-- Boss joueur après un verrouillage chez un autre : toujours rien.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select is((select jury from public.depots_du_boss(current_setting('t.k')::uuid)), null, 'Boss joueur : jury toujours nul');
reset role;

-- Aucun dépôt noté ni aucun vote : rien à verrouiller.
update public.campagne set statut = 'prete' where slug = 'votel';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99000000-0000-4000-8000-0000000000b3","role":"authenticated"}', true);
select is((select note_jury from public.depots_du_boss(current_setting('t.l')::uuid)), false, 'dépôt sans audit : pas noté');
select throws_ok($$select public.verrouiller_votes(current_setting('t.l')::uuid)$$, 'P0001', 'Aucun vote à verrouiller.', 'aucun vote : refusé');
reset role;

-- publiee : plus de vote (déclencheur coupé le temps de l'aller-retour d'étape).
alter table public.campagne disable trigger campagne_transition;
update public.campagne set statut = 'publiee' where slug = 'votel';
set local role authenticated;
select throws_ok($$select public.voter(current_setting('t.l')::uuid, '99000000-0000-4000-8000-0000000000f6', 5, null)$$,
  'P0001', 'Le vote est ouvert pendant la délibération seulement.', 'publiee : vote refusé');
select is_empty($$select * from public.depots_du_boss(current_setting('t.l')::uuid)$$, 'publiee : aucune ligne');
reset role;
alter table public.campagne enable trigger campagne_transition;

-- Participation supprimée : son vote part avec elle (cascade).
delete from public.participation where id = '99000000-0000-4000-8000-0000000000f1';
select is((select count(*)::integer from public.vote_boss where participation_id = '99000000-0000-4000-8000-0000000000f1'), 0,
  'participation supprimée : son vote part avec elle');

select * from finish();
rollback;
