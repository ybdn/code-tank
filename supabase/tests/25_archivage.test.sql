-- Archivage 30 jours après la publication (story 6.3, FR32, AD-11) : passer_echues('archiver') et archiver_campagne, chemins rendus, résultats
-- toujours lisibles (classement public, mon_entretien et rapport du candidat), campagne bloquée archivée aussi, rien avant 30 jours.
-- Boss b1 à b4 : a1 publiée depuis 31 jours, a2 depuis 29 jours, a3 prete, a4 publiée depuis 40 jours et bloquée. Candidats c1 (a1), c4 (a4).
begin;
create extension if not exists pgtap with schema extensions;
select plan(22);

insert into auth.users (id, email)
select ('99500000-0000-4000-8000-0000000000' || h)::uuid, h || '@example.org' from unnest(array['b1', 'b2', 'b3', 'b4', 'c1', 'c2', 'c4']) h;
insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
select ('99500000-0000-4000-8000-0000000000' || h)::uuid, '995' || h, 'arch_' || h, now(), '2026-11-25', now(), 'actif'
from unnest(array['b1', 'b2', 'b3', 'b4', 'c1', 'c2', 'c4']) h;
insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
  ouverture_inscriptions, cloture_depot, date_resultats)
select 'arch' || n, ('99500000-0000-4000-8000-0000000000b' || n)::uuid, 'Titre ' || n, 'Thème', 'Brief', array['Go'], 'publique', 'joueur', 10,
  now() - interval '60 days', now() - interval '45 days', now() - interval '35 days'
from generate_series(1, 4) n;
update public.campagne set statut = 'ouverte' where slug like 'arch%';
update public.campagne set statut = 'deliberation' where slug like 'arch%';
update public.campagne set statut = 'prete' where slug like 'arch%';
update public.campagne set statut = 'publiee', publiee_le = case slug when 'arch1' then now() - interval '31 days' when 'arch2' then now() - interval '29 days'
  else now() - interval '40 days' end where slug in ('arch1', 'arch2', 'arch4');
update public.campagne set bloquee_le = now(), motif_blocage = 'Motif' where slug = 'arch4';
select set_config('t.a' || substr(slug, 5), id::text, true) from public.campagne where slug like 'arch%';
insert into public.participation (id, campagne_id, compte_id, connaissance_envoi_le) values
  ('99500000-0000-4000-8000-0000000000f1', current_setting('t.a1')::uuid, '99500000-0000-4000-8000-0000000000c1', now()),
  ('99500000-0000-4000-8000-0000000000f2', current_setting('t.a2')::uuid, '99500000-0000-4000-8000-0000000000c2', now()),
  ('99500000-0000-4000-8000-0000000000f4', current_setting('t.a4')::uuid, '99500000-0000-4000-8000-0000000000c4', now());
insert into public.depot (participation_id, chemin_stockage, chemin_filtre, sha256, nb_fichiers, nb_tokens_estime, presentation, droit_declare_le)
select ('99500000-0000-4000-8000-0000000000f' || n)::uuid,
  current_setting('t.a' || n) || '/99500000-0000-4000-8000-0000000000f' || n || '/99500000-0000-4000-8000-00000000000' || n || '.zip',
  current_setting('t.a' || n) || '/99500000-0000-4000-8000-0000000000f' || n || '/99500000-0000-4000-8000-00000000000' || n || '.filtre.zip',
  repeat('a', 64), 1, 100, 'Présentation', now()
from unnest(array['1', '2', '4']) n;

-- Droits.
select is_empty($$
  select f, r from unnest(array['public.archiver_campagne(uuid)', 'public.passer_echues(text)']) f, unnest(array['anon', 'authenticated']) r
  where has_function_privilege(r, f, 'execute')
$$, 'anon et authenticated n''exécutent ni archiver_campagne ni passer_echues');
select ok(has_function_privilege('service_role', 'public.archiver_campagne(uuid)', 'execute') and has_function_privilege('service_role', 'public.passer_echues(text)', 'execute'),
  'le rôle de service les exécute');
select is_empty($$select 1 from information_schema.routine_privileges where grantee = 'PUBLIC' and routine_name in ('archiver_campagne', 'passer_echues')$$,
  'PUBLIC n''en exécute aucune');

-- Avant : le classement de a1 est public, le candidat lit son entretien et son rapport.
create temp table avant as select to_jsonb(k) as ligne from public.classement k where k.slug = 'arch1';
grant select on avant to anon, authenticated;
set local role anon;
select is((select count(*) from public.classement where slug = 'arch1'), 1::bigint, 'publiée : le classement est lisible par tous');
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99500000-0000-4000-8000-0000000000c1","role":"authenticated"}', true);
select is((select count(*) from public.mon_entretien where slug = 'arch1') + (select count(*) from public.rapport where slug = 'arch1'), 2::bigint, 'publiée : entretien et rapport lisibles');
reset role;

-- Cron : passer_echues('archiver').
set local role service_role;
select is(public.passer_echues('archiver') - 'chemins', '{"n": 2, "echecs": 0}'::jsonb, 'deux campagnes publiées depuis plus de 30 jours (dont la bloquée) sont archivées');
select is(public.passer_echues('archiver'), '{"n": 0, "echecs": 0, "chemins": []}'::jsonb, 'second passage : rien');
reset role;
select is((select string_agg(slug || '=' || statut, ' ' order by slug) from public.campagne where slug like 'arch%'),
  'arch1=archivee arch2=publiee arch3=prete arch4=archivee', 'a1 et a4 archivées ; a2 (29 jours) et a3 (prete) intactes');

-- Chemins : archiver_campagne les rend (a2, à la main : le cron ne l'aurait pas choisie).
set local role service_role;
select is((select array(select unnest(public.archiver_campagne(current_setting('t.a2')::uuid)) order by 1)),
  array(select x from unnest(array[
    current_setting('t.a2') || '/99500000-0000-4000-8000-0000000000f2/99500000-0000-4000-8000-000000000002.zip',
    current_setting('t.a2') || '/99500000-0000-4000-8000-0000000000f2/99500000-0000-4000-8000-000000000002.filtre.zip']) x order by 1),
  'le zip et l''archive filtrée sont rendus');
select is(public.archiver_campagne(current_setting('t.a2')::uuid), null, 'déjà archivée : null, rien à effacer deux fois');
select is(public.archiver_campagne(current_setting('t.a3')::uuid), null, 'prete : on n''archive pas ce qui n''est pas publié');
select is(public.archiver_campagne(gen_random_uuid()), null, 'campagne inconnue : null');
reset role;
select is((select statut from public.campagne where slug = 'arch3'), 'prete', 'a3 reste prete');

-- Après : les résultats sont lisibles comme avant.
set local role anon;
select is((select jsonb_agg(to_jsonb(k)) from public.classement k where k.slug = 'arch1')::text, (select jsonb_agg(ligne)::text from avant),
  'archivée : le classement public est identique (pseudos, scores, rangs)');
select is((select count(*) from public.classement where slug = 'arch2'), 1::bigint, 'a2 archivée à la main : classement lisible');
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"99500000-0000-4000-8000-0000000000c1","role":"authenticated"}', true);
select is((select count(*) from public.mon_entretien where slug = 'arch1') + (select count(*) from public.rapport where slug = 'arch1'), 2::bigint, 'archivée : entretien et rapport toujours lisibles');
select set_config('request.jwt.claims', '{"sub":"99500000-0000-4000-8000-0000000000b1","role":"authenticated"}', true);
select is((select count(*) from public.classement where slug = 'arch1'), 1::bigint, 'archivée : le Boss lit le classement');
select throws_ok($$select public.publier_campagne(current_setting('t.a1')::uuid)$$, null, null, 'archivée : on ne publie plus');
select is((select count(*) from public.depots_du_boss(current_setting('t.a1')::uuid)), 0::bigint, 'archivée : plus d''archive à télécharger');
reset role;
-- La campagne bloquée reste cachée (AD-10) malgré l'archivage.
set local role anon;
select is((select count(*) from public.classement where slug = 'arch4'), 0::bigint, 'archivée et bloquée : le classement reste fermé');
reset role;
select is((select count(*) from public.depot where participation_id::text like '99500000%'), 3::bigint, 'les lignes de dépôt restent : seul le code part');
select is((select count(*) from public.campagne where slug in ('arch1', 'arch2', 'arch4') and publiee_le is not null), 3::bigint, 'publiee_le reste posée');

select * from finish();
rollback;
