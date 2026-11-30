-- Classement, départage et disqualification (story 5.4, SPECS § 7, AD-8, AD-9) : droits de la vue classement, de decision et de
-- enregistrer_decision ; scores calculés (exemple du § 7 : agents 80 et 70, Boss 4 et 9 → 66,7 et 76,7), rang partagé, audit en
-- échec, podium ; décisions et refus ; vue fermée avant le verrouillage des votes (vote à l'aveugle), par rôle.
-- Boss J (campagne J, juge), Boss K (campagne K, joueur), Boss L (campagne L, juge, votes jamais verrouillés), candidats C1 à C4,
-- autre compte A, admin. J : d1 de C1 (agents 80, Boss 4, manipulation relevée par Sudo), d2 de C2 (70, Boss 9, alerte de manipulation),
-- d3 de C3 (70, Boss 9, propre), d4 de C4 (audit pitch en échec), participation f5 de A sans dépôt ; K : d6 de C1 (80), d7 de C2 (60) ;
-- L : d8 de C1 (80).
begin;
create extension if not exists pgtap with schema extensions;
select plan(58);

insert into auth.users (id, email)
select ('99100000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org'
from unnest(array['b1', 'b2', 'b3', 'b4', 'c1', 'c2', 'c3', 'c4', 'aa', 'ad']) h;
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
select ('99100000-0000-4000-8000-0000000000' || h)::uuid, '991' || h, 'deci_' || h, now(), '2026-11-25', now(), 'actif'
from unnest(array['b1', 'b2', 'b3', 'b4', 'c1', 'c2', 'c3', 'c4', 'aa', 'ad']) h;
update public.compte set role = 'admin' where id = '99100000-0000-4000-8000-0000000000ad';
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
select s, ('99100000-0000-4000-8000-0000000000' || b)::uuid, 'Titre ' || s, 'Thème', 'Brief', array['Go'], 'publique', r, 10,
  now() - interval '2 days', now() - interval '1 day', now() + interval '5 days'
from (values ('decij', 'b1', 'juge'), ('decik', 'b2', 'joueur'), ('decil', 'b3', 'juge'), ('decim', 'b4', 'juge')) v(s, b, r);
update public.campagne set statut = 'ouverte' where slug like 'deci%';
select set_config('t.' || substr(slug, 5), id::text, true) from public.campagne where slug like 'deci%';

insert into public.participation (id, campagne_id, compte_id, connaissance_envoi_le)
select ('99100000-0000-4000-8000-0000000000f' || n)::uuid, current_setting('t.' || c)::uuid,
  ('99100000-0000-4000-8000-0000000000' || h)::uuid, now()
from (values (1, 'j', 'c1'), (2, 'j', 'c2'), (3, 'j', 'c3'), (4, 'j', 'c4'), (5, 'j', 'aa'), (6, 'k', 'c1'), (7, 'k', 'c2'),
  (8, 'l', 'c1')) v(n, c, h);
-- M : trois dépôts à égalité (agents 70, Boss 5) de C1, C2 et C3, votes verrouillés.
insert into public.participation (id, campagne_id, compte_id, connaissance_envoi_le)
select ('99100000-0000-4000-8000-0000000000f' || n)::uuid, current_setting('t.m')::uuid, ('99100000-0000-4000-8000-0000000000' || h)::uuid, now()
from (values ('9', 'c1'), ('a', 'c2'), ('b', 'c3')) v(n, h);
insert into public.depot (id, participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, note_outillage, presentation, droit_declare_le)
select ('99100000-0000-4000-8000-0000000000d' || n)::uuid, ('99100000-0000-4000-8000-0000000000f' || n)::uuid,
  'aaaaaaaa-0000-4000-8000-00000000000' || n || '/bbbbbbbb-0000-4000-8000-000000000000/cccccccc-0000-4000-8000-000000000000.zip',
  repeat('a', 64), 1, 100, 7, 'Présentation', now()
from unnest(array['9', 'a', 'b']) n;
insert into public.audit (depot_id, jure, statut, resultat)
select ('99100000-0000-4000-8000-0000000000d' || n)::uuid, j.jure, 'termine', jsonb_build_object(
  'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', 7, 'justification', 'Justification', 'preuves', '[]'::jsonb))
    from public.critere where jure = j.jure and not calcule),
  'points_forts', '[]'::jsonb, 'a_ameliorer', '[]'::jsonb,
  'manipulation_detectee', jsonb_build_object('detectee', false, 'preuves', '[]'::jsonb), 'verdict', 'convaincu', 'replique', 'Réplique')
from unnest(array['9', 'a', 'b']) n, (select distinct jure from public.critere) j;
insert into public.vote_boss (participation_id, note, verrouille_le)
select ('99100000-0000-4000-8000-0000000000f' || n)::uuid, 5, now() from unnest(array['9', 'a', 'b']) n;

-- Note de chaque dépôt, la même à tous les critères, outillage compris : 8 donne 80, 7 donne 70.
create temp table notes (n integer, note integer);
insert into notes values (1, 8), (2, 7), (3, 7), (4, 7), (6, 8), (7, 6), (8, 8);
insert into public.depot (id, participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, note_outillage,
  alerte_manipulation, presentation, droit_declare_le)
select ('99100000-0000-4000-8000-0000000000d' || n)::uuid, ('99100000-0000-4000-8000-0000000000f' || n)::uuid,
  'aaaaaaaa-0000-4000-8000-00000000000' || n || '/bbbbbbbb-0000-4000-8000-000000000000/cccccccc-0000-4000-8000-000000000000.zip',
  repeat('a', 64), 1, 100, note, n = 2, 'Présentation', now()
from notes;
insert into public.audit (depot_id, jure, statut, resultat)
select ('99100000-0000-4000-8000-0000000000d' || x.n)::uuid, j.jure,
  case when x.n = 4 and j.jure = 'pitch' then 'echec' else 'termine' end,
  case when not (x.n = 4 and j.jure = 'pitch') then jsonb_build_object(
    'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', x.note, 'justification', 'Justification',
      'preuves', '[]'::jsonb)) from public.critere where jure = j.jure and not calcule),
    'points_forts', '[]'::jsonb, 'a_ameliorer', '[]'::jsonb,
    'manipulation_detectee', jsonb_build_object('detectee', x.n = 1 and j.jure = 'sudo', 'preuves', '[]'::jsonb),
    'verdict', 'convaincu', 'replique', 'Réplique de ' || j.jure) end
from notes x, (select distinct jure from public.critere) j;

-- Droits : classement en lecture pour authenticated seul ; decision fermée à tous ; enregistrer_decision pour authenticated seul.
select is(has_table_privilege('service_role', 'public.classement', 'select'), false, 'classement : le rôle de service ne le lit pas');
select ok(has_table_privilege('authenticated', 'public.classement', 'select'), 'classement : authenticated le lit');
select is((select reloptions from pg_class where oid = 'public.classement'::regclass), array['security_invoker=false'],
  'classement : security_invoker = false (droits du propriétaire, filtre dans la vue)');
select ok((select relrowsecurity from pg_class where oid = 'public.decision'::regclass), 'decision : RLS active');
select is_empty($$
  select r from unnest(array['anon', 'authenticated', 'service_role']) r
  where has_table_privilege(r, 'public.decision', 'select,insert,update,delete,truncate,references,trigger')
$$, 'decision : aucun droit pour anon, authenticated ni le rôle de service');
select is_empty($$select 1 from pg_policies where tablename = 'decision'$$, 'decision : aucune politique');
select is_empty($$
  select r from unnest(array['anon', 'service_role']) r
  where has_function_privilege(r, 'public.enregistrer_decision(uuid, uuid, text, text)', 'execute')
$$, 'anon et le rôle de service n''exécutent pas enregistrer_decision');
select ok(has_function_privilege('authenticated', 'public.enregistrer_decision(uuid, uuid, text, text)', 'execute'),
  'authenticated exécute enregistrer_decision');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC' and routine_name = 'enregistrer_decision'$$,
  'PUBLIC ne l''exécute pas');
select is_empty($$
  select table_name from information_schema.columns
  where table_schema = 'public' and table_name in ('decision', 'vote_boss', 'depot', 'audit', 'participation') and column_name like '%score%'
$$, 'aucun score stocké');

-- Délibération : pas de décision.
update public.campagne set statut = 'deliberation' where slug like 'deci%';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select is_empty($$select 1 from public.classement$$, 'délibération : classement vide');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'departage', 'Raison')$$,
  'P0001', 'On décide une fois la délibération terminée.', 'délibération : pas de décision');
reset role;
update public.campagne set statut = 'prete' where slug like 'deci%';

-- Prête, votes non verrouillés : le Boss juge ne lit pas le classement (vote à l'aveugle) et ne décide pas.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select is_empty($$select 1 from public.classement$$, 'Boss juge sans verrouillage : classement vide');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'departage', 'Raison')$$,
  'P0001', 'Verrouille tes votes avant de décider.', 'Boss juge sans verrouillage : pas de décision');
reset role;
-- J verrouillé : votes 4, 9 et 9 (d4, en échec, n'en exige pas). L ne l'est jamais.
insert into public.vote_boss (participation_id, note, verrouille_le) values
  ('99100000-0000-4000-8000-0000000000f1', 4, now()), ('99100000-0000-4000-8000-0000000000f2', 9, now()),
  ('99100000-0000-4000-8000-0000000000f3', 9, now());
insert into public.vote_boss (participation_id, note) values ('99100000-0000-4000-8000-0000000000f8', 5);

-- Boss juge verrouillé : exemple du § 7, rang partagé, audit en échec, podium, inscrit sans dépôt absent.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select is((select count(*) from public.classement), 4::bigint, 'quatre lignes : l''inscrit sans dépôt n''apparaît pas, ni les autres campagnes');
select is((select score from public.classement where participation_id = '99100000-0000-4000-8000-0000000000f1'), 66.7,
  'exemple du § 7 : agents 80, Boss 4 → 66,7');
select is((select score from public.classement where participation_id = '99100000-0000-4000-8000-0000000000f2'), 76.7,
  'exemple du § 7 : agents 70, Boss 9 → 76,7');
select results_eq($$select participation_id, statut, score_agents, score, rang, podium, a_departager from public.classement
    order by participation_id$$,
  $$values ('99100000-0000-4000-8000-0000000000f1'::uuid, 'classe', 80.0, 66.7, 3::bigint, true, false),
    ('99100000-0000-4000-8000-0000000000f2'::uuid, 'classe', 70.0, 76.7, 1::bigint, true, true),
    ('99100000-0000-4000-8000-0000000000f3'::uuid, 'classe', 70.0, 76.7, 1::bigint, true, true),
    ('99100000-0000-4000-8000-0000000000f4'::uuid, 'echec', null, null, null, false, false)$$,
  'rang partagé à égalité, trois classés : podium ; audit en échec : ni score ni rang');
select is((select decisions from public.classement where participation_id = '99100000-0000-4000-8000-0000000000f2'), '[]'::jsonb,
  'aucune décision pour l''instant');
select throws_ok($$select * from public.decision$$, '42501', null, 'Boss juge : ne lit pas decision directement');

-- Refus (409 côté serveur : P0001 ; 404 : CT404).
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f1', 'departage', 'Raison')$$,
  'P0001', 'Aucune égalité à départager pour ce dépôt.', 'départage sans égalité : refusé');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f4', 'departage', 'Raison')$$,
  'P0001', 'Aucune égalité à départager pour ce dépôt.', 'départage d''un dépôt sans score : refusé');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f3', 'disqualification', 'Raison')$$,
  'P0001', 'Aucune manipulation relevée sur ce dépôt.', 'disqualification sans manipulation : refusée');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'departage', E' \n ')$$,
  'P0001', 'Justification vide : explique ta décision.', 'justification vide : refusée');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'departage', null)$$,
  'P0001', 'Justification vide : explique ta décision.', 'justification absente : refusée');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'departage', repeat('a', 1001))$$,
  'P0001', 'Justification trop longue : 1 000 caractères au plus.', 'justification de 1 001 caractères : refusée');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'autre', 'Raison')$$,
  'P0001', 'Décision refusée : départage ou disqualification.', 'type inconnu : refusé');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f5', 'departage', 'Raison')$$,
  'CT404', 'Dépôt introuvable.', 'participation sans dépôt : 404');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f6', 'departage', 'Raison')$$,
  'CT404', 'Dépôt introuvable.', 'participation d''une autre campagne : 404');
select throws_ok($$select public.enregistrer_decision(current_setting('t.k')::uuid, '99100000-0000-4000-8000-0000000000f6', 'departage', 'Raison')$$,
  'CT404', 'Campagne introuvable.', 'campagne d''un autre Boss : 404');

-- Départage : f2 passe devant f3.
select is(public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'departage', E'  Plus lisible. \n'),
  '{"type": "departage", "justification": "Plus lisible."}'::jsonb, 'départage enregistré, justification sans espaces de bord');
select results_eq($$select participation_id, rang, podium, a_departager, departage from public.classement
    where statut = 'classe' order by participation_id$$,
  $$values ('99100000-0000-4000-8000-0000000000f1'::uuid, 3::bigint, true, false, false),
    ('99100000-0000-4000-8000-0000000000f2'::uuid, 1::bigint, true, false, true),
    ('99100000-0000-4000-8000-0000000000f3'::uuid, 2::bigint, true, false, false)$$,
  'le départagé passe devant ; plus d''égalité');
select is((select decisions from public.classement where participation_id = '99100000-0000-4000-8000-0000000000f2'),
  '[{"type": "departage", "justification": "Plus lisible."}]'::jsonb, 'la décision et sa justification sont dans la vue');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'departage', 'Encore')$$,
  'P0001', 'Cette décision est déjà enregistrée.', 'départage déjà enregistré : refusé');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f3', 'departage', 'Raison')$$,
  'P0001', 'Aucune égalité à départager pour ce dépôt.', 'plus d''égalité : refusé');

-- Disqualification de f1 (manipulation relevée par Sudo seule) : déduite du classement, plus de podium à deux classés.
select is(public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f1', 'disqualification', 'Phrase adressée au jury.'),
  '{"type": "disqualification", "justification": "Phrase adressée au jury."}'::jsonb, 'disqualification (manipulation_detectee de Sudo) enregistrée');
select results_eq($$select participation_id, statut, rang, podium from public.classement
    where statut in ('classe', 'disqualifie') order by participation_id$$,
  $$values ('99100000-0000-4000-8000-0000000000f1'::uuid, 'disqualifie', null::bigint, false),
    ('99100000-0000-4000-8000-0000000000f2'::uuid, 'classe', 1::bigint, false),
    ('99100000-0000-4000-8000-0000000000f3'::uuid, 'classe', 2::bigint, false)$$,
  'disqualifié sans rang, moins de trois classés : pas de podium');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f1', 'disqualification', 'Encore')$$,
  'P0001', 'Cette décision est déjà enregistrée.', 'disqualification déjà enregistrée : refusée');
-- Disqualification de f2 (alerte de manipulation du scan) : f3 reste seul classé.
select is(public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'disqualification', 'Alerte confirmée.') ->> 'type',
  'disqualification', 'disqualification (alerte de manipulation) enregistrée');
select results_eq($$select participation_id, statut, rang from public.classement order by participation_id$$,
  $$values ('99100000-0000-4000-8000-0000000000f1'::uuid, 'disqualifie', null::bigint),
    ('99100000-0000-4000-8000-0000000000f2'::uuid, 'disqualifie', null),
    ('99100000-0000-4000-8000-0000000000f3'::uuid, 'classe', 1),
    ('99100000-0000-4000-8000-0000000000f4'::uuid, 'echec', null)$$,
  'deux disqualifiés déduits du classement');
reset role;
select is((select count(*) from public.decision where campagne_id = current_setting('t.j')::uuid), 3::bigint, 'trois décisions rangées');

-- Boss joueur : classement lisible (scores des agents seuls), aucune décision.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000b2","role":"authenticated"}', true);
select results_eq($$select participation_id, score_agents, score, rang, podium, manipulation from public.classement order by participation_id$$,
  $$values ('99100000-0000-4000-8000-0000000000f6'::uuid, 80.0, 80.0, 1::bigint, false, null::boolean),
    ('99100000-0000-4000-8000-0000000000f7'::uuid, 60.0, 60.0, 2::bigint, false, null)$$,
  'Boss joueur : score final = score des agents, pas de podium à deux classés, pas de manipulation');
select is((select count(*) from public.classement where notes is not null), 0::bigint, 'Boss joueur en prete : notes par critère nulles (AD-9)');
select throws_ok($$select public.enregistrer_decision(current_setting('t.k')::uuid, '99100000-0000-4000-8000-0000000000f6', 'departage', 'Raison')$$,
  'P0001', 'Seul le Boss juge décide.', 'Boss joueur : ne décide rien');
reset role;

-- Boss juge L, votes non verrouillés : classement vide.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000b3","role":"authenticated"}', true);
select is_empty($$select 1 from public.classement$$, 'autre Boss juge non verrouillé : classement vide');
select throws_ok($$select public.enregistrer_decision(current_setting('t.l')::uuid, '99100000-0000-4000-8000-0000000000f8', 'departage', 'Raison')$$,
  'P0001', 'Verrouille tes votes avant de décider.', 'autre Boss juge non verrouillé : pas de décision');
reset role;

-- Boss juge M, trois ex æquo : départage de A puis de B (décisions à des instants distincts) → rangs 1, 2, 3.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000b4","role":"authenticated"}', true);
select results_eq($$select participation_id, rang, a_departager from public.classement order by participation_id$$,
  $$values ('99100000-0000-4000-8000-0000000000f9'::uuid, 1::bigint, true), ('99100000-0000-4000-8000-0000000000fa'::uuid, 1, true),
    ('99100000-0000-4000-8000-0000000000fb'::uuid, 1, true)$$, 'trois ex æquo : rang 1 partagé, tous à départager');
select is(public.enregistrer_decision(current_setting('t.m')::uuid, '99100000-0000-4000-8000-0000000000f9', 'departage', 'A d''abord.') ->> 'type',
  'departage', 'départage de A');
reset role;
update public.decision set decide_le = now() - interval '2 minutes' where participation_id = '99100000-0000-4000-8000-0000000000f9';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000b4","role":"authenticated"}', true);
select is(public.enregistrer_decision(current_setting('t.m')::uuid, '99100000-0000-4000-8000-0000000000fa', 'departage', 'Puis B.') ->> 'type',
  'departage', 'départage de B');
reset role;
update public.decision set decide_le = now() - interval '1 minute' where participation_id = '99100000-0000-4000-8000-0000000000fa';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000b4","role":"authenticated"}', true);
select results_eq($$select participation_id, rang, a_departager, podium from public.classement order by participation_id$$,
  $$values ('99100000-0000-4000-8000-0000000000f9'::uuid, 1::bigint, false, true), ('99100000-0000-4000-8000-0000000000fa'::uuid, 2, false, true),
    ('99100000-0000-4000-8000-0000000000fb'::uuid, 3, false, true)$$, 'l''ordre des départages compte : rangs 1, 2, 3');
reset role;

-- Candidat, autre compte, admin : rien ; visiteur et rôle de service : refus.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000c2","role":"authenticated"}', true);
select is_empty($$select 1 from public.classement$$, 'candidat : classement vide');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'departage', 'Raison')$$,
  'CT404', 'Campagne introuvable.', 'candidat : ne décide pas');
select set_config('request.jwt.claims', '{"sub":"99100000-0000-4000-8000-0000000000ad","role":"authenticated"}', true);
select is_empty($$select 1 from public.classement$$, 'admin : classement vide');
select throws_ok($$select public.enregistrer_decision(current_setting('t.j')::uuid, '99100000-0000-4000-8000-0000000000f2', 'departage', 'Raison')$$,
  'CT404', 'Campagne introuvable.', 'admin : ne décide pas');
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
select is_empty($$select 1 from public.classement$$, 'visiteur : classement vide avant publication');
select throws_ok($$select public.enregistrer_decision(gen_random_uuid(), gen_random_uuid(), 'departage', 'Raison')$$,
  '42501', null, 'visiteur : n''exécute pas enregistrer_decision');
reset role;
set local role service_role;
select throws_ok($$select * from public.classement$$, '42501', null, 'rôle de service : ne lit pas classement');
select throws_ok($$select public.enregistrer_decision(gen_random_uuid(), gen_random_uuid(), 'departage', 'Raison')$$,
  '42501', null, 'rôle de service : n''exécute pas enregistrer_decision');
reset role;

select * from finish();
rollback;
