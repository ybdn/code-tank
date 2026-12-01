-- Fonctions du socle ; qui exécute quoi : …_droits.sql.

-- Compte les lignes de l'empreinte pour l'action dans la fenêtre : au-delà du maximum, renvoie le nombre de secondes à
-- attendre ; sinon enregistre l'appel et renvoie 0. Le verrou consultatif (par empreinte et action, levé en fin de
-- transaction) sérialise deux requêtes simultanées : le dernier créneau n'en laisse passer qu'une.
-- La purge ne touche que les lignes de plus de 24 heures de cette empreinte.
create function public.consommer_debit(p_empreinte text, p_action text, p_maximum integer, p_fenetre_s integer)
returns integer
language plpgsql set search_path = ''
as $$
declare
  v_nb integer;
  v_premier timestamptz;
begin
  if p_maximum < 1 or p_fenetre_s not between 1 and 86400 then
    raise exception 'Limite de débit mal réglée.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_empreinte || ':' || p_action, 0));
  delete from public.debit where empreinte = p_empreinte and le < now() - interval '24 hours';
  select count(*), min(le) into v_nb, v_premier
  from public.debit
  where empreinte = p_empreinte and action = p_action and le > now() - make_interval(secs => p_fenetre_s);
  if v_nb >= p_maximum then
    return greatest(1, ceil(extract(epoch from v_premier + make_interval(secs => p_fenetre_s) - now()))::integer);
  end if;
  insert into public.debit (empreinte, action) values (p_empreinte, p_action);
  return 0;
end
$$;

-- true si le bail est pris. L'INSERT ... ON CONFLICT DO UPDATE ... WHERE est atomique : la ligne existante est verrouillée, et
-- la condition d'expiration est réévaluée après l'attente, si bien que de deux appels simultanés un seul peut réussir.
create function public.prendre_verrou(p_nom text, p_detenteur text, p_secondes integer)
returns boolean
language plpgsql set search_path = ''
as $$
declare
  v_nom text;
begin
  if p_secondes not between 1 and 3600 then
    raise exception 'Durée du bail mal réglée.';
  end if;
  insert into public.verrou as v (nom, detenteur, expire_le)
  values (p_nom, p_detenteur, clock_timestamp() + make_interval(secs => p_secondes))
  on conflict (nom) do update set detenteur = excluded.detenteur, expire_le = excluded.expire_le
  where v.expire_le <= clock_timestamp()
  returning v.nom into v_nom;
  return v_nom is not null;
end
$$;

-- true si le bail est rendu ; false si le nom n'est pas tenu par ce détenteur (autre détenteur, ou bail expiré puis repris).
create function public.rendre_verrou(p_nom text, p_detenteur text)
returns boolean
language plpgsql set search_path = ''
as $$
begin
  delete from public.verrou where nom = p_nom and detenteur = p_detenteur;
  return found;
end
$$;

-- Gardes des RPC (AD-1) : l'appelant vient du JWT (auth.uid()), jamais d'un paramètre.
create function public.est_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.compte where id = auth.uid() and role = 'admin' and etat = 'actif')
$$;

create function public.compte_actif()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.compte where id = auth.uid() and etat = 'actif')
$$;

-- Crée le compte de p_compte. Réservée au rôle de service (AD-1) : le site l'appelle après avoir vérifié la session
-- (p_compte = id de l'utilisateur vérifié) et passé la limite par IP ; la version de la charte vient de son serveur.
-- L'identifiant GitHub vient de auth.identities (écrite par Auth seul), jamais d'un paramètre. Messages fixes : le site
-- les renvoie tels quels en 409.
create function public.creer_compte(p_compte uuid, p_pseudo text, p_version_charte text, p_charte_acceptee boolean, p_majeur boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_github text;
  v_mode text;
  v_contrainte text;
begin
  select provider_id into v_github from auth.identities where user_id = p_compte and provider = 'github';
  if v_github is null then
    raise exception 'Seule la connexion GitHub permet de créer un compte.';
  end if;
  -- Mode d'accès (SPECS § 3) : ouvert, le compte naît actif ; liste_attente, en attente ; ferme, aucune inscription.
  select mode_acces into v_mode from public.reglage;
  if coalesce(v_mode, 'ferme') = 'ferme' then
    raise exception 'Les inscriptions sont fermées pour le moment.';
  end if;
  if p_charte_acceptee is not true then
    raise exception 'Accepte la charte pour créer ton compte.';
  end if;
  if p_majeur is not true then
    raise exception 'Il faut avoir 18 ans ou plus.';
  end if;
  if p_pseudo is null or p_pseudo !~ '^[A-Za-z0-9_-]{3,39}$' then
    raise exception 'Le pseudo fait 3 à 39 caractères : lettres sans accent, chiffres, tiret ou souligné.';
  end if;
  if p_version_charte is null or char_length(p_version_charte) not between 1 and 40 then
    raise exception 'Version de la charte invalide.';
  end if;
  insert into public.compte (id, github_id, pseudo, charte_acceptee_le, version_charte, majeur_declare_le, etat)
  values (p_compte, v_github, p_pseudo, now(), p_version_charte, now(), case v_mode when 'ouvert' then 'actif' else 'en_attente' end);
exception
  -- Les contraintes d'unicité tranchent, même entre deux appels simultanés.
  when unique_violation then
    get stacked diagnostics v_contrainte = constraint_name;
    if v_contrainte = 'compte_pseudo_unique' then
      raise exception 'Ce pseudo est déjà pris.';
    end if;
    raise exception 'Tu as déjà un compte.';
end
$$;

-- Règle le mode d'accès (AD-3). Exécutable par authenticated : la garde est_admin() vit ici, pas dans la route.
create function public.regler_mode_acces(p_mode text)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  if p_mode is null or p_mode not in ('ouvert', 'liste_attente', 'ferme') then
    raise exception 'Mode d''accès inconnu.';
  end if;
  update public.reglage set mode_acces = p_mode where id; -- WHERE exigé par pg-safeupdate sous PostgREST
end
$$;

-- Change le pseudo de l'appelant tant que son compte est en liste d'attente (SPECS § 3 : figé une fois actif ; un compte
-- suspendu l'a été actif, il reste figé). Même règle et mêmes messages que creer_compte.
create function public.changer_pseudo(p_pseudo text)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if p_pseudo is null or p_pseudo !~ '^[A-Za-z0-9_-]{3,39}$' then
    raise exception 'Le pseudo fait 3 à 39 caractères : lettres sans accent, chiffres, tiret ou souligné.';
  end if;
  update public.compte set pseudo = p_pseudo where id = auth.uid() and etat = 'en_attente';
  if not found then
    raise exception 'Ton pseudo ne se change plus : il est figé une fois ton compte actif.';
  end if;
exception
  when unique_violation then
    raise exception 'Ce pseudo est déjà pris.';
end
$$;

-- Campagnes du Boss (story 2.1) -----------------------------------------------------------------

-- Gardes (AD-1, AD-3, AD-10) : appelées par les RPC du Boss, après le verrou de la ligne. Être Boss, c'est boss_id = auth.uid().
create function public.est_boss(p_campagne uuid)
returns boolean
language sql stable set search_path = ''
as $$
  select exists (select 1 from public.campagne where id = p_campagne and boss_id = auth.uid())
$$;

-- Vivante : non bloquée et échéance non passée. L'échéance court aussi pendant un blocage (AD-10).
create function public.campagne_vivante(p_campagne uuid)
returns boolean
language sql stable set search_path = ''
as $$
  select exists (select 1 from public.campagne where id = p_campagne and bloquee_le is null and now() <= date_resultats)
$$;

-- Graphe des transitions (AD-2), quel que soit l'écrivain, rôle de service compris : une campagne naît brouillon ; expiree
-- s'atteint depuis toute étape avant publiee. La suppression d'un brouillon passe par supprimer_brouillon.
create function public.garder_transition()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if new.statut <> 'brouillon' then
      raise exception 'Une campagne naît en brouillon.';
    end if;
  elsif new.statut is distinct from old.statut and (old.statut, new.statut) not in (
    ('brouillon', 'ouverte'), ('ouverte', 'deliberation'), ('deliberation', 'prete'), ('prete', 'publiee'), ('publiee', 'archivee'),
    ('brouillon', 'expiree'), ('ouverte', 'expiree'), ('deliberation', 'expiree'), ('prete', 'expiree')
  ) then
    raise exception 'Transition de statut interdite.';
  end if;
  return new;
end
$$;
create trigger campagne_transition before insert or update of statut on public.campagne
  for each row execute function public.garder_transition();

-- Contrôle des réglages, commun à creer_campagne et modifier_campagne : messages clairs avant les contraintes de la table,
-- qui restent le dernier mot. Bornes de 30 et 15 jours comptées à l'heure de Paris, comme les contraintes. Les textes
-- sont contrôlés une fois débarrassés des blancs de bord (espace, tabulation, retours, espace insécable), comme ils sont
-- enregistrés.
create function public.verifier_reglages(p_titre text, p_theme text, p_brief text, p_langages text[], p_visibilite text,
  p_role_boss text, p_max_participants integer, p_ouverture timestamptz, p_cloture timestamptz, p_resultats timestamptz)
returns void
language plpgsql set search_path = ''
as $$
begin
  if char_length(btrim(p_titre, E' \t\r\n\u00a0')) not between 1 and 120 or p_titre is null then
    raise exception 'Le titre fait 1 à 120 caractères.';
  end if;
  if char_length(btrim(p_theme, E' \t\r\n\u00a0')) not between 1 and 200 or p_theme is null then
    raise exception 'Le thème fait 1 à 200 caractères.';
  end if;
  if char_length(btrim(p_brief, E' \t\r\n\u00a0')) not between 1 and 2000 or p_brief is null then
    raise exception 'Le brief fait 1 à 2 000 caractères.';
  end if;
  if coalesce(cardinality(p_langages), 0) not between 1 and 20
    or exists (select 1 from unnest(p_langages) l where l is null or char_length(btrim(l, E' \t\r\n\u00a0')) not between 1 and 40) then
    raise exception 'Indique de 1 à 20 langages, de 40 caractères au plus chacun.';
  end if;
  if p_visibilite is null or p_visibilite not in ('publique', 'invitation') then
    raise exception 'La visibilité est publique ou sur invitation.';
  end if;
  if p_role_boss is null or p_role_boss not in ('juge', 'joueur') then
    raise exception 'Ton rôle est juge ou joueur.';
  end if;
  if p_max_participants is null or p_max_participants not between 1 and 10 then
    raise exception 'Le nombre de places va de 1 à 10.';
  end if;
  if p_ouverture is null or p_cloture is null or p_resultats is null
    or exists (select 1 from unnest(array[p_ouverture, p_cloture, p_resultats]) d
      where extract(year from d at time zone 'Europe/Paris') not between 2000 and 2100) then
    raise exception 'Les trois dates sont obligatoires, entre 2000 et 2100.';
  end if;
  if not (p_ouverture < p_cloture and p_cloture < p_resultats) then
    raise exception 'Les dates se suivent : ouverture des inscriptions, clôture du dépôt, puis résultats.';
  end if;
  if p_cloture at time zone 'Europe/Paris' > (p_ouverture at time zone 'Europe/Paris') + interval '30 days' then
    raise exception 'La clôture du dépôt tombe au plus 30 jours après l''ouverture des inscriptions.';
  end if;
  if p_resultats at time zone 'Europe/Paris' > (p_cloture at time zone 'Europe/Paris') + interval '15 days' then
    raise exception 'Les résultats tombent au plus 15 jours après la clôture du dépôt.';
  end if;
  if p_resultats <= now() then
    raise exception 'La date des résultats est déjà passée.';
  end if;
end
$$;

-- Crée la campagne de l'appelant en brouillon et renvoie son slug : titre en minuscules sans accent, tirets, puis 6
-- caractères hexadécimaux aléatoires. Une seule campagne active par Boss : l'index unique partiel tranche, même entre deux
-- appels simultanés. Pas de ligne à verrouiller ni de campagne_vivante ici : la campagne n'existe pas encore. Un brouillon
-- échu de l'appelant, que la garde campagne_vivante empêche de supprimer, passe d'abord en expiree (arête d'AD-2) pour ne
-- pas garder la place active ; bloqué, il reste tel quel (AD-10). Les autres étapes échues relèvent de la tâche quotidienne.
-- Une campagne sur invitation reçoit son lien secret (story 2.4) : 256 bits de pgcrypto en hexadécimal.
-- Exécutable par authenticated (PostgREST l'expose) : toutes les règles vivent ici.
create function public.creer_campagne(p_titre text, p_theme text, p_brief text, p_langages text[], p_visibilite text,
  p_role_boss text, p_max_participants integer, p_ouverture_inscriptions timestamptz, p_cloture_depot timestamptz,
  p_date_resultats timestamptz)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_base text;
  v_slug text;
  v_contrainte text;
begin
  -- Verrou partagé sur le compte de l'appelant : une suspension (for update) qui se valide en même temps attend la fin de la
  -- création et expire aussi la nouvelle campagne, au lieu de la laisser en brouillon sous un Boss suspendu.
  perform 1 from public.compte where id = auth.uid() and etat = 'actif' for share;
  if not found then
    raise exception 'Seul un compte actif crée une campagne.';
  end if;
  perform public.verifier_reglages(p_titre, p_theme, p_brief, p_langages, p_visibilite, p_role_boss, p_max_participants,
    p_ouverture_inscriptions, p_cloture_depot, p_date_resultats);
  -- Son Boss le sait (il en crée une autre) et un brouillon n'a ni participant ni fichier : expiration_prevenue_le évite l'e-mail.
  update public.campagne set statut = 'expiree', expiration_prevenue_le = now()
  where boss_id = auth.uid() and statut = 'brouillon' and bloquee_le is null and now() > date_resultats;
  -- shortcut: translittération latin-1 seulement (œ, æ, ß, ł, š… deviennent un tiret), passer à unaccent si les titres l'exigent.
  v_base := trim(both '-' from left(trim(both '-' from regexp_replace(
    translate(lower(p_titre), 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿ', 'aaaaaaceeeeiiiinooooouuuuyy'), '[^a-z0-9]+', '-', 'g')), 50));
  -- Un titre sans lettre latine ni chiffre donne un slug fait du seul suffixe.
  v_slug := concat_ws('-', nullif(v_base, ''), left(replace(gen_random_uuid()::text, '-', ''), 6));
  insert into public.campagne (slug, boss_id, titre, theme, brief, langages, visibilite, role_boss, max_participants,
    ouverture_inscriptions, cloture_depot, date_resultats, jeton_invitation)
  values (v_slug, auth.uid(), btrim(p_titre, E' \t\r\n\u00a0'), btrim(p_theme, E' \t\r\n\u00a0'), btrim(p_brief, E' \t\r\n\u00a0'),
    array(select btrim(l, E' \t\r\n\u00a0') from unnest(p_langages) l), p_visibilite, p_role_boss, p_max_participants,
    p_ouverture_inscriptions, p_cloture_depot, p_date_resultats,
    case when p_visibilite = 'invitation' then encode(extensions.gen_random_bytes(32), 'hex') end);
  return v_slug;
exception
  when unique_violation then
    get stacked diagnostics v_contrainte = constraint_name;
    if v_contrainte = 'campagne_active_unique' then
      raise exception 'Tu as déjà une campagne en cours : une seule à la fois.';
    end if;
    raise exception 'La création a échoué. Réessaie.';
end
$$;

-- Modifie les réglages d'une campagne en brouillon ou ouverte tant que les règles ne sont pas figées (premier dépôt).
-- Campagne absente ou appelant qui n'en est pas le Boss : « Campagne introuvable. » en CT404, que le site change en 404.
-- Lien d'invitation (story 2.4) : posé au passage sur invitation, gardé tant qu'elle le reste, retiré au passage en publique.
create function public.modifier_campagne(p_campagne uuid, p_titre text, p_theme text, p_brief text, p_langages text[],
  p_visibilite text, p_role_boss text, p_max_participants integer, p_ouverture_inscriptions timestamptz,
  p_cloture_depot timestamptz, p_date_resultats timestamptz)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_statut text;
  v_figees timestamptz;
  v_visibilite text;
begin
  select statut, regles_figees_le, visibilite into v_statut, v_figees, v_visibilite from public.campagne where id = p_campagne for update;
  if not found or not public.est_boss(p_campagne) then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est bloquée ou échue : elle ne se modifie plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_statut not in ('brouillon', 'ouverte') or v_figees is not null then
    raise exception 'Les règles sont figées : la campagne ne se modifie plus.';
  end if;
  perform public.verifier_reglages(p_titre, p_theme, p_brief, p_langages, p_visibilite, p_role_boss, p_max_participants,
    p_ouverture_inscriptions, p_cloture_depot, p_date_resultats);
  -- Inscrits (story 2.3) : jamais plus d'inscrits que de places, jamais de Boss juge inscrit à sa campagne, et la
  -- visibilité figée dès le premier inscrit (passée sur invitation, la campagne échapperait à ses inscrits).
  if p_visibilite <> v_visibilite and exists (select 1 from public.participation where campagne_id = p_campagne and etat = 'inscrit') then
    raise exception 'La visibilité ne change plus une fois qu''il y a des inscrits.';
  end if;
  if p_max_participants < (select count(*) from public.participation where campagne_id = p_campagne and etat = 'inscrit') then
    raise exception 'Il y a déjà plus d''inscrits que ce nombre de places.';
  end if;
  if p_role_boss = 'juge' and exists (select 1 from public.participation
    where campagne_id = p_campagne and compte_id = auth.uid() and etat = 'inscrit') then
    raise exception 'Tu es inscrit à ta campagne : désinscris-toi avant d''en devenir le juge.';
  end if;
  update public.campagne set titre = btrim(p_titre, E' \t\r\n\u00a0'), theme = btrim(p_theme, E' \t\r\n\u00a0'), brief = btrim(p_brief, E' \t\r\n\u00a0'),
    langages = array(select btrim(l, E' \t\r\n\u00a0') from unnest(p_langages) l), visibilite = p_visibilite, role_boss = p_role_boss,
    max_participants = p_max_participants, ouverture_inscriptions = p_ouverture_inscriptions,
    cloture_depot = p_cloture_depot, date_resultats = p_date_resultats,
    jeton_invitation = case when p_visibilite = 'invitation' then coalesce(jeton_invitation, encode(extensions.gen_random_bytes(32), 'hex')) end
  where id = p_campagne;
end
$$;

-- Supprime un brouillon de l'appelant ; toute autre étape refuse (AD-2). Un brouillon échu ne se supprime pas (garde
-- campagne_vivante) : creer_campagne le fait passer en expiree.
create function public.supprimer_brouillon(p_campagne uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_statut text;
begin
  select statut into v_statut from public.campagne where id = p_campagne for update;
  if not found or not public.est_boss(p_campagne) then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est bloquée ou échue : elle ne se supprime plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_statut <> 'brouillon' then
    raise exception 'Seul un brouillon se supprime.';
  end if;
  delete from public.campagne where id = p_campagne;
end
$$;

-- Ouverture et lecture publique (story 2.2) ----------------------------------------------------------

-- Ouvre un brouillon de l'appelant (AD-2) : il devient visible selon sa visibilité. « Brouillon complet » = ce que tiennent
-- déjà verifier_reglages et les contraintes de la table : rien d'autre à revérifier, sauf la clôture des dépôts, qui doit
-- être à venir. Mêmes gardes, dans le même ordre, que modifier_campagne.
create function public.ouvrir_campagne(p_campagne uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_statut text;
  v_cloture timestamptz;
begin
  select statut, cloture_depot into v_statut, v_cloture from public.campagne where id = p_campagne for update;
  if not found or not public.est_boss(p_campagne) then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est bloquée ou échue : elle ne s''ouvre plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_statut <> 'brouillon' then
    raise exception 'Seul un brouillon s''ouvre.';
  end if;
  if v_cloture <= now() then
    raise exception 'La clôture des dépôts est déjà passée.';
  end if;
  update public.campagne set statut = 'ouverte' where id = p_campagne;
end
$$;

-- Campagne calculée (AD-1, AD-2, AD-10, AD-13) : vue du calculé, avec les droits de son propriétaire (security_invoker =
-- false), pour campagne_phase et lire_invitation seules ; aucun client ne la lit (elle porte boss_id et le jeton). Hors
-- d'elle : bloquées, brouillons, expirées.
-- Phase d'une campagne ouverte : pas de fin d'inscription distincte, inscription et dépôt sont ouverts ensemble (SPECS § 3).
create view public.campagne_calculee with (security_invoker = false) as
select c.id, c.slug, c.titre, c.theme, c.brief, c.langages, c.visibilite, c.role_boss, c.max_participants,
  c.ouverture_inscriptions, c.cloture_depot, c.date_resultats, c.statut,
  -- Calculé, jamais stocké (story 2.3) : la vue lit participation avec les droits de son propriétaire.
  -- Une participation à une campagne non publiée disparaît avec son compte (supprimer_compte, story 6.4) : la place se libère.
  c.max_participants - (select count(*) from public.participation p where p.campagne_id = c.id and p.etat = 'inscrit')::integer
    as places_restantes,
  case
    when c.statut <> 'ouverte' then c.statut
    when now() < c.ouverture_inscriptions then 'a_venir'
    when now() < c.cloture_depot then 'inscriptions'
    else 'depots_clos'
  end as phase,
  coalesce(b.pseudo, 'compte supprimé') as boss_pseudo,
  c.boss_id, c.jeton_invitation
from public.campagne c
left join public.compte b on b.id = c.boss_id
where c.bloquee_le is null and c.statut not in ('brouillon', 'expiree');

-- Campagne vue du public : la visibilité se tient ici et nulle part ailleurs. Visible : publique, ou dont l'appelant est le
-- Boss, ou à laquelle il est inscrit (story 2.4 ; un inscrit retiré ne la voit plus). Ni boss_id, ni motif_blocage, ni le
-- jeton d'invitation ; le Boss est dit par son pseudo, seule donnée publique d'un compte.
create view public.campagne_phase with (security_invoker = false) as
select v.id, v.slug, v.titre, v.theme, v.brief, v.langages, v.visibilite, v.role_boss, v.max_participants,
  v.ouverture_inscriptions, v.cloture_depot, v.date_resultats, v.statut, v.places_restantes, v.phase, v.boss_pseudo
from public.campagne_calculee v
where v.visibilite = 'publique' or v.boss_id = (select auth.uid())
  or exists (select 1 from public.participation p where p.campagne_id = v.id and p.compte_id = (select auth.uid()) and p.etat = 'inscrit');


-- Inscription et désinscription (story 2.3) ---------------------------------------------------------------

-- Inscrit l'appelant à une campagne publique en phase d'inscription (AD-1, AD-2, SPECS § 3 et § 9) : premier arrivé, premier
-- servi, sous le verrou de la ligne campagne, si bien que deux inscriptions simultanées ne dépassent jamais les places. Un
-- brouillon, une campagne expirée ou bloquée répondent « introuvable ». Une campagne sur invitation aussi (story 2.4), sauf
-- avec son jeton exact (le lien secret), pour son Boss ou pour un inscrit, comme campagne_phase ; une campagne publique
-- ignore le jeton. Le jeton ne figure dans aucun message. Un Boss juge ne s'inscrit pas à sa campagne ; un Boss joueur y occupe une place. Exécutable par authenticated (PostgREST
-- l'expose) : toutes les règles vivent ici, limite de débit par compte comprise.
create function public.sinscrire(p_campagne uuid, p_connaissance boolean, p_jeton text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne for update;
  if not found or v_c.statut in ('brouillon', 'expiree') or v_c.bloquee_le is not null
    or (v_c.visibilite = 'invitation' and v_c.boss_id is distinct from auth.uid() and p_jeton is distinct from v_c.jeton_invitation
      and not exists (select 1 from public.participation where campagne_id = p_campagne and compte_id = auth.uid() and etat = 'inscrit')) then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est échue : on ne s''y inscrit plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_c.statut <> 'ouverte' or now() < v_c.ouverture_inscriptions or now() >= v_c.cloture_depot then
    raise exception 'Les inscriptions ne sont pas ouvertes.';
  end if;
  if v_c.boss_id = auth.uid() and v_c.role_boss = 'juge' then
    raise exception 'Tu juges cette campagne : tu ne t''y inscris pas.';
  end if;
  if p_connaissance is not true then
    raise exception 'Coche la case : ton code sera envoyé à Anthropic.';
  end if;
  if exists (select 1 from public.participation where campagne_id = p_campagne and compte_id = auth.uid() and etat = 'inscrit') then
    raise exception 'Tu es déjà inscrit.';
  end if;
  if (select count(*) from public.participation where campagne_id = p_campagne and etat = 'inscrit') >= v_c.max_participants then
    raise exception 'La campagne est complète.';
  end if;
  -- Limite par compte (AD-1) : 20 inscriptions réussies par 24 h, sous l'empreinte SHA-256 de l'id (debit.empreinte exige
  -- 64 caractères hexadécimaux). Elle borne les allers-retours inscription et désinscription.
  if public.consommer_debit(encode(sha256(convert_to(auth.uid()::text || ':compte', 'UTF8')), 'hex'), 'inscription', 20, 86400) > 0 then
    raise exception 'Trop d''inscriptions depuis ton compte. Réessaie plus tard.' using errcode = 'CT429';
  end if;
  insert into public.participation (campagne_id, compte_id, connaissance_envoi_le)
  values (p_campagne, auth.uid(), now())
  on conflict (campagne_id, compte_id) do update
    set etat = 'inscrit', connaissance_envoi_le = now(), inscrit_le = now(), retire_le = null;
end
$$;

-- Désinscrit l'appelant tant que la délibération n'a pas commencé (statut ouverte) et qu'il n'a ni dépôt ni réception en
-- attente : sa ligne passe à retire et sa place se libère. Mêmes gardes, dans le même ordre, que sinscrire (sans jeton : sur invitation, l'inscrit et le Boss voient la
-- campagne) ; pas de limite de débit (sinscrire borne déjà les allers-retours).
create function public.se_desinscrire(p_campagne uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne for update;
  if not found or v_c.statut in ('brouillon', 'expiree') or v_c.bloquee_le is not null
    or (v_c.visibilite = 'invitation' and v_c.boss_id is distinct from auth.uid()
      and not exists (select 1 from public.participation where campagne_id = p_campagne and compte_id = auth.uid() and etat = 'inscrit')) then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est échue : on ne s''en désinscrit plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_c.statut <> 'ouverte' then
    raise exception 'La délibération a commencé : tu ne peux plus te désinscrire.';
  end if;
  -- Un dépôt appartient à un inscrit (story 3.3) : il se retire d'abord, par retirer_depot qui rend ses archives à effacer,
  -- ce qui n'est possible qu'avant la clôture et hors contrôle en cours.
  if exists (select 1 from public.reception r join public.participation p on p.id = r.participation_id
    where p.campagne_id = p_campagne and p.compte_id = auth.uid() and r.statut = 'en_attente') then
    raise exception 'Ton dépôt est en cours de contrôle : attends son résultat pour te désinscrire.';
  end if;
  if exists (select 1 from public.depot d join public.participation p on p.id = d.participation_id
    where p.campagne_id = p_campagne and p.compte_id = auth.uid()) then
    if now() >= v_c.cloture_depot then
      raise exception 'Le dépôt est clos : tu ne peux plus te désinscrire.';
    end if;
    raise exception 'Retire d''abord ton dépôt pour te désinscrire.';
  end if;
  update public.participation set etat = 'retire', retire_le = now()
  where campagne_id = p_campagne and compte_id = auth.uid() and etat = 'inscrit';
  if not found then
    raise exception 'Tu n''es pas inscrit à cette campagne.';
  end if;
  -- Une réception refusée ne survit pas au départ : sa présentation reviendrait à la réinscription. Son zip est effacé par
  -- prive au refus (story 3.4).
  -- Si cet effacement a échoué, objets_abandonnes (story 6.6) rend le zip resté au bucket.
  delete from public.reception r using public.participation p
  where p.id = r.participation_id and p.campagne_id = p_campagne and p.compte_id = auth.uid();
end
$$;


-- Invitation (story 2.4) -------------------------------------------------------------------------------------------

-- Campagne d'un lien d'invitation, pour un compte connecté : mêmes colonnes que campagne_phase, jeton jamais rendu. Jeton
-- hors forme ou inconnu, campagne bloquée, brouillon ou expirée : « Campagne introuvable. » en CT404, message fixe.
-- Pas de limite de débit : 256 bits aléatoires ne se devinent pas par essais.
create function public.lire_invitation(p_jeton text)
returns setof public.campagne_phase
language plpgsql stable security definer set search_path = ''
as $$
begin
  return query
  select v.id, v.slug, v.titre, v.theme, v.brief, v.langages, v.visibilite, v.role_boss, v.max_participants,
    v.ouverture_inscriptions, v.cloture_depot, v.date_resultats, v.statut, v.places_restantes, v.phase, v.boss_pseudo
  from public.campagne_calculee v
  where p_jeton ~ '^[0-9a-f]{64}$' and v.jeton_invitation = p_jeton;
  if not found then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
end
$$;

-- Nouveau lien pour une campagne sur invitation de l'appelant : l'ancien n'ouvre plus rien, les inscrits gardent leur accès
-- (campagne_phase les voit par leur participation). Mêmes gardes, dans le même ordre, que modifier_campagne. Rend le jeton.
create function public.regenerer_invitation(p_campagne uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_visibilite text;
  v_jeton text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  select visibilite into v_visibilite from public.campagne where id = p_campagne for update;
  if not found or not public.est_boss(p_campagne) then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est bloquée ou échue : son lien ne change plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_visibilite <> 'invitation' then
    raise exception 'Seule une campagne sur invitation a un lien.';
  end if;
  update public.campagne set jeton_invitation = v_jeton where id = p_campagne;
  return v_jeton;
end
$$;


-- Dépôt (story 3.3) ------------------------------------------------------------------------------------------------

-- Participation de l'appelant s'il peut déposer maintenant dans la campagne, sinon le refus de deposer. Mêmes gardes,
-- dans le même ordre, que se_desinscrire, puis la phase de dépôt (mêmes bornes que sinscrire) et le Boss juge (un Boss
-- joueur inscrit dépose, SPECS § 2), puis la réception en attente. Sans verrou : la route d'URL d'envoi la lit pour ne pas signer un envoi voué au refus,
-- deposer la rappelle sous le verrou de la campagne. Exécutable par authenticated : elle ne rend que l'id de sa propre
-- participation.
create function public.peut_deposer(p_campagne uuid)
returns uuid
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
  v_participation uuid;
begin
  select * into v_c from public.campagne where id = p_campagne;
  select id into v_participation from public.participation where campagne_id = p_campagne and compte_id = auth.uid() and etat = 'inscrit';
  if v_c.id is null or v_c.statut in ('brouillon', 'expiree') or v_c.bloquee_le is not null
    or (v_c.visibilite = 'invitation' and v_c.boss_id is distinct from auth.uid() and v_participation is null) then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est échue : on n''y dépose plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if now() >= v_c.cloture_depot then
    raise exception 'La date limite de dépôt est passée.';
  end if;
  if v_c.statut <> 'ouverte' or now() < v_c.ouverture_inscriptions then
    raise exception 'Le dépôt n''est pas ouvert.';
  end if;
  if v_c.boss_id = auth.uid() and v_c.role_boss = 'juge' then
    raise exception 'Tu juges cette campagne : tu n''y déposes pas.';
  end if;
  if v_participation is null then
    raise exception 'Tu n''es pas inscrit à cette campagne.';
  end if;
  -- Pas d'envoi pendant qu'un autre attend son contrôle : il serait refusé et resterait dans le bucket.
  if exists (select 1 from public.reception where participation_id = v_participation and statut = 'en_attente') then
    raise exception 'Ton dépôt précédent est en cours de contrôle.';
  end if;
  return v_participation;
end
$$;

-- Dépose le zip déjà envoyé au chemin p_chemin (AD-1, AD-2, SPECS § 4) : crée la réception en_attente que prive contrôlera
-- (story 3.4), ou remplace une réception refusée. Sous le verrou de la campagne, avec les gardes de peut_deposer. Le chemin
-- doit être celui que la route a signé pour cette participation et l'objet doit être arrivé dans le bucket ; un chemin déjà
-- porté par une réception ou un dépôt est refusé. Textes rognés de leurs blancs de bord ; demande vide : aucune. Le premier
-- dépôt de la campagne fige ses règles et le rôle du Boss. Exécutable par authenticated (PostgREST l'expose) : toutes les
-- règles vivent ici, limite de débit par compte comprise.
-- L'archive d'une réception refusée est effacée par prive au refus ; si cet effacement a échoué, objets_abandonnes (story 6.6)
-- la rend une fois la réception remplacée.
create function public.deposer(p_campagne uuid, p_chemin text, p_presentation text, p_demande text, p_droit_declare boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_participation uuid;
  v_presentation text := btrim(p_presentation, E' \t\r\n\u00a0');
  v_demande text := nullif(btrim(p_demande, E' \t\r\n\u00a0'), '');
begin
  perform 1 from public.campagne where id = p_campagne for update;
  v_participation := public.peut_deposer(p_campagne);
  if p_droit_declare is not true then
    raise exception 'Coche la case : tu dois avoir le droit de déposer ce code.';
  end if;
  if v_presentation is null or char_length(v_presentation) not between 1 and 500 then
    raise exception 'La présentation fait entre 1 et 500 caractères.';
  end if;
  if char_length(v_demande) > 80 then
    raise exception 'La demande fait 80 caractères au plus.';
  end if;
  if p_chemin is null
    or p_chemin !~ ('^' || p_campagne || '/' || v_participation || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.zip$')
    or not exists (select 1 from storage.objects where bucket_id = 'depots' and name = p_chemin)
    or exists (select 1 from public.reception where chemin_stockage = p_chemin)
    or exists (select 1 from public.depot where chemin_stockage = p_chemin) then
    raise exception 'Ton archive n''est pas arrivée : recommence l''envoi.';
  end if;
  -- Limite par compte (AD-1) : 10 dépôts par 24 h, sous l'empreinte SHA-256 de l'id, comme sinscrire.
  if public.consommer_debit(encode(sha256(convert_to(auth.uid()::text || ':compte', 'UTF8')), 'hex'), 'depot', 10, 86400) > 0 then
    raise exception 'Trop de dépôts depuis ton compte. Réessaie plus tard.' using errcode = 'CT429';
  end if;
  insert into public.reception (participation_id, chemin_stockage, presentation, demande, droit_declare_le)
  values (v_participation, p_chemin, v_presentation, v_demande, now())
  on conflict (participation_id) do update
    set chemin_stockage = excluded.chemin_stockage, presentation = excluded.presentation, demande = excluded.demande,
      droit_declare_le = excluded.droit_declare_le, statut = 'en_attente', motifs = null, tentatives = 0, cree_le = now();
  update public.campagne set regles_figees_le = coalesce(regles_figees_le, now()) where id = p_campagne;
end
$$;

-- Chemins de stockage d'un dépôt : le zip et l'archive filtrée (AD-11). Seul chemin d'effacement des archives : l'appelant
-- efface ce qu'elle rend. Réservée au rôle de service ; retirer_depot l'appelle avec les droits de son propriétaire.
create function public.effacer_archives(d public.depot)
returns text[]
language sql immutable set search_path = ''
as $$
  select array_remove(array[d.chemin_stockage, d.chemin_filtre], null)
$$;

-- Retire le dépôt de l'appelant avant la délibération (statut ouverte, avant la clôture), sous le verrou de la campagne, et
-- rend les chemins à effacer (effacer_archives) : la route les efface du bucket. Mêmes gardes, dans le même ordre, que
-- se_desinscrire. Refusé tant qu'une réception attend son contrôle (prive pourrait l'accepter juste après). L'inscription
-- reste : le candidat peut redéposer.
create function public.retirer_depot(p_campagne uuid)
returns text[]
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
  v_depot public.depot%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne for update;
  if not found or v_c.statut in ('brouillon', 'expiree') or v_c.bloquee_le is not null
    or (v_c.visibilite = 'invitation' and v_c.boss_id is distinct from auth.uid()
      and not exists (select 1 from public.participation where campagne_id = p_campagne and compte_id = auth.uid() and etat = 'inscrit')) then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est échue : on n''y retire plus de dépôt.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_c.statut <> 'ouverte' or now() >= v_c.cloture_depot then
    raise exception 'Le dépôt est clos : tu ne peux plus le retirer.';
  end if;
  if exists (select 1 from public.reception r join public.participation p on p.id = r.participation_id
    where p.campagne_id = p_campagne and p.compte_id = auth.uid() and r.statut = 'en_attente') then
    raise exception 'Ton dépôt est en cours de contrôle : attends son résultat pour le retirer.';
  end if;
  delete from public.depot d using public.participation p
  where p.id = d.participation_id and p.campagne_id = p_campagne and p.compte_id = auth.uid()
  returning d.* into v_depot;
  if not found then
    raise exception 'Tu n''as pas de dépôt dans cette campagne.' using errcode = 'CT404';
  end if;
  return public.effacer_archives(v_depot);
end
$$;


-- Contrôle des réceptions par prive (story 3.4) -------------------------------------------------------------------------
-- Réservées au rôle de service (AD-1) ; chacune verrouille d'abord la ligne campagne (AD-2), comme deposer et retirer_depot.
-- Une réception en_attente ne change pas sous prive : deposer, retirer_depot et se_desinscrire la refusent tant qu'elle attend.

-- Compte un essai de contrôle avant qu'il commence ; rend le nouveau nombre, ou null si la réception n'attend plus.
create function public.noter_tentative_reception(p_reception uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_tentatives integer;
begin
  perform 1 from public.campagne c join public.participation p on p.campagne_id = c.id
    join public.reception r on r.participation_id = p.id where r.id = p_reception for update of c;
  update public.reception set tentatives = tentatives + 1 where id = p_reception and statut = 'en_attente'
  returning tentatives into v_tentatives;
  return v_tentatives;
end
$$;

-- Refuse une réception en attente avec ses motifs ([{ code, message }], message lu par le candidat) et rend son chemin, que
-- prive efface (SPECS § 4 : on ne garde pas le fichier) ; null si elle n'attendait plus : rien à faire.
create function public.refuser_reception(p_reception uuid, p_motifs jsonb)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_chemin text;
begin
  if jsonb_typeof(p_motifs) is distinct from 'array' or jsonb_array_length(p_motifs) = 0 then
    raise exception 'Motifs de refus mal formés.';
  end if;
  if exists (select 1 from jsonb_array_elements(p_motifs) m
    where jsonb_typeof(m -> 'code') is distinct from 'string' or jsonb_typeof(m -> 'message') is distinct from 'string') then
    raise exception 'Motifs de refus mal formés.';
  end if;
  perform 1 from public.campagne c join public.participation p on p.campagne_id = c.id
    join public.reception r on r.participation_id = p.id where r.id = p_reception for update of c;
  update public.reception set statut = 'refusee', motifs = p_motifs where id = p_reception and statut = 'en_attente'
  returning chemin_stockage into v_chemin;
  return v_chemin;
end
$$;

-- Accepte une réception en attente (SPECS § 4, AD-6, AD-11) : crée le dépôt de la participation, ou remplace l'ancien, avec
-- ce que prive a mesuré et ce que le candidat a déclaré (recopié de la réception), puis supprime la réception. Rend les
-- chemins de l'ancien dépôt (effacer_archives), que prive efface ; vide sans ancien dépôt. Le zip déposé reste
-- (chemin_stockage, sha256 est son empreinte) avec l'archive filtrée, déjà écrite par prive à côté de lui.
-- Refusée si la campagne n'est plus ouverte, vivante et non bloquée : rien ne change sous une délibération ou une modération.
create function public.accepter_depot(p_reception uuid, p_chemin_filtre text, p_sha256 text, p_nb_fichiers integer,
  p_fichiers_exclus jsonb, p_nb_tokens_estime integer, p_faits jsonb, p_note_outillage integer, p_alerte_manipulation boolean,
  p_alertes_integrite jsonb)
returns text[]
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
  v_r public.reception%rowtype;
  v_ancien public.depot%rowtype;
begin
  select c.* into v_c from public.campagne c join public.participation p on p.campagne_id = c.id
    join public.reception r on r.participation_id = p.id where r.id = p_reception for update of c;
  select * into v_r from public.reception where id = p_reception and statut = 'en_attente';
  if not found then
    raise exception 'Réception introuvable ou déjà traitée.' using errcode = 'CT404';
  end if;
  if v_c.statut <> 'ouverte' or not public.campagne_vivante(v_c.id) then
    raise exception 'La campagne n''accepte plus de dépôt.' using errcode = 'CT409';
  end if;
  -- L'archive filtrée est celle de ce zip (même nom, suffixe .filtre.zip) et doit être arrivée dans le bucket.
  if p_chemin_filtre is distinct from regexp_replace(v_r.chemin_stockage, '\.zip$', '.filtre.zip')
    or not exists (select 1 from storage.objects where bucket_id = 'depots' and name = p_chemin_filtre) then
    raise exception 'Archive filtrée absente.';
  end if;
  delete from public.depot where participation_id = v_r.participation_id returning * into v_ancien;
  insert into public.depot (participation_id, chemin_stockage, chemin_filtre, sha256, nb_fichiers, fichiers_exclus,
    nb_tokens_estime, faits, note_outillage, alerte_manipulation, alertes_integrite, presentation, demande, droit_declare_le)
  values (v_r.participation_id, v_r.chemin_stockage, p_chemin_filtre, p_sha256, p_nb_fichiers, p_fichiers_exclus,
    p_nb_tokens_estime, p_faits, p_note_outillage, p_alerte_manipulation, p_alertes_integrite, v_r.presentation, v_r.demande,
    v_r.droit_declare_le);
  delete from public.reception where id = p_reception;
  return case when v_ancien.id is null then '{}'::text[] else public.effacer_archives(v_ancien) end;
end
$$;


-- Délibération (story 4.2) ------------------------------------------------------------------------------------------

-- Coût en dollars d'un appel au modèle du jury (Opus 5.5, SPECS § 6), seule source des tarifs (AD-5, AD-8) : changer de modèle
-- change cette fonction, dans la même PR. Par million de tokens : entrée 4 $, sortie 20 $, écriture de cache 8 $ (cache d'une
-- heure : 2 × l'entrée), lecture de cache 0,40 $ (0,1 × l'entrée) ; lots (Batches) à moitié prix. Interne : aucun rôle ne
-- l'exécute (…_droits.sql), seules estimer_pire_cas et enregistrer_audit l'appellent, avec les droits de postgres.
create function public.cout_tokens(p_entree numeric, p_sortie numeric, p_ecriture_cache numeric, p_lecture_cache numeric,
  p_lot boolean)
returns numeric
language sql immutable set search_path = ''
as $$
  select (p_entree * 4 + p_sortie * 20 + p_ecriture_cache * 8 + p_lecture_cache * 0.4) / 1000000
    * case when p_lot then 0.5 else 1 end
$$;

-- Pire cas en dollars des audits à envoyer de la campagne (SPECS § 6, AD-6) : chaque couple dépôt × juré sans audit, ou dont
-- l'audit est en echec ou a_envoyer (créé par lancer_deliberation, que prive revérifie avant l'envoi), hors dépôts trop_gros. Tokens : nb_tokens_exact s'il existe, sinon nb_tokens_estime. Pire cas :
-- aucune lecture de cache (tout le code part en écriture de cache), 15 000 tokens produits par juré, prix des lots (tarifs :
-- cout_tokens). Contrôle :
-- 10 dépôts × 4 jurés × 100 000 tokens = 22 $. Lue par le site pour l'affichage, revérifiée par lancer_deliberation (4.3) et
-- prive (4.5). Exécutable par authenticated (PostgREST l'expose) : le Boss de la campagne seul, sinon 42501, et seulement
-- après la clôture des dépôts ; et par le rôle de service (prive), à tout moment.
create function public.estimer_pire_cas(p_campagne uuid)
returns numeric
language plpgsql stable security definer set search_path = ''
as $$
declare
  c_tokens_sortie constant numeric := 15000; -- par juré, réflexion comprise
begin
  -- current_user vaut le propriétaire sous security definer : le rôle posé par PostgREST (set local role) se lit dans 'role'.
  if (current_setting('role') <> 'service_role' and not public.est_boss(p_campagne))
    or exists (select 1 from public.campagne where id = p_campagne and statut = 'expiree') then
    raise exception 'Campagne introuvable.' using errcode = '42501';
  end if;
  -- Avant la clôture, la somme suivie dépôt après dépôt donnerait au Boss la taille du code de chaque concurrent, qu'il ne
  -- lit pas (RLS de depot) : refus, sauf pour le rôle de service. Après la clôture, les dépôts ne changent plus.
  if current_setting('role') <> 'service_role'
    and now() < (select cloture_depot from public.campagne where id = p_campagne) then
    raise exception 'Les dépôts ne sont pas encore clos.';
  end if;
  return (
    select coalesce(sum(public.cout_tokens(0, c_tokens_sortie, coalesce(d.nb_tokens_exact, d.nb_tokens_estime), 0, true)), 0)
    from public.depot d
    join public.participation p on p.id = d.participation_id
    cross join (select distinct jure from public.critere) j
    where p.campagne_id = p_campagne and not d.trop_gros
      and not exists (select 1 from public.audit a where a.depot_id = d.id and a.jure = j.jure and a.statut in ('en_cours', 'termine'))
  );
end
$$;


-- Lancement de la délibération (story 4.3, AD-4, AD-5) --------------------------------------------------------------

-- Dépensé par les lancements de la campagne (AD-5) : somme des cout_usd de ses audits. Même garde qu'estimer_pire_cas : le Boss
-- de la campagne (42501 sinon) ou le rôle de service ; lue par la route d'estimation, que le Boss ne lit pas audit sous RLS.
create function public.depense_audits(p_campagne uuid)
returns numeric
language plpgsql stable security definer set search_path = ''
as $$
begin
  if (current_setting('role') <> 'service_role' and not public.est_boss(p_campagne))
    or exists (select 1 from public.campagne where id = p_campagne and statut = 'expiree') then
    raise exception 'Campagne introuvable.' using errcode = '42501';
  end if;
  return (select coalesce(sum(a.cout_usd), 0) from public.audit a join public.depot d on d.id = a.depot_id
    join public.participation p on p.id = d.participation_id where p.campagne_id = p_campagne);
end
$$;

-- Lance la délibération de la campagne du Boss p_compte avec sa clé (SPECS § 6, § 9). Réservée au rôle de service : le site
-- teste d'abord la clé (préfixe, jeton d'abonnement, count_tokens : règles de la route) et passe l'id vérifié du compte, que la
-- fonction revérifie. Tous les refus passent avant la moindre écriture, et la clé n'est rangée qu'en dernier (Vault :
-- secret `cle_boss_<campagne_id>`, que le nom suffit à retrouver) ; ses 4 derniers caractères vont dans cle_fin. Part de
-- `ouverte` (dépôts clos) ou de `deliberation` sans clé (relance) ; trois lancements au plus ; au moins 48 h avant
-- date_resultats (la borne de la route estimation, sans piège de changement d'heure) ; dépensé (somme des cout_usd de tous les
-- lancements) + pire cas ≤ plafond. Crée en a_envoyer les audits manquants, et remet en a_envoyer ceux en echec (cout_usd
-- et usage gardés : le plafond porte sur le cumul de ce qui a été payé, usage en garde le détail), sauf pour un dépôt trop_gros.
-- La clé ne figure dans aucun message : aucun raise ne la cite, ni notice. Messages fixes, sauf l'écart du plafond (un montant).
-- shortcut: cout_usd est nul tant qu'un audit est en_cours (enregistrer_audit l'écrit au retour) : il n'entre pas dans le dépensé ; la clôture ne
-- laisse un audit en_cours qu'abandonné en echec (cloturer_deliberation forcée), donc sans coût compté : à revoir si prive lit un lot abandonné.
create function public.lancer_deliberation(p_compte uuid, p_campagne uuid, p_cle text, p_plafond_usd numeric,
  p_version_engagements text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
  v_depense numeric;
  v_pire numeric;
  v_nom constant text := 'cle_boss_' || p_campagne;
begin
  select * into v_c from public.campagne where id = p_campagne and boss_id = p_compte for update;
  if not found then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not exists (select 1 from public.compte where id = p_compte and etat = 'actif') then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_c.bloquee_le is not null or now() > v_c.date_resultats then
    raise exception 'Cette campagne est bloquée ou échue : la délibération ne part plus.';
  end if;
  if v_c.statut not in ('ouverte', 'deliberation') then
    raise exception 'La délibération se lance quand la campagne est ouverte et ses dépôts clos.';
  end if;
  if v_c.statut = 'ouverte' and now() < v_c.cloture_depot then
    raise exception 'Les dépôts ne sont pas encore clos.';
  end if;
  if exists (select 1 from public.reception r join public.participation p on p.id = r.participation_id
    where p.campagne_id = p_campagne and r.statut = 'en_attente') then
    raise exception 'Un dépôt est encore en cours de contrôle.';
  end if;
  if now() > v_c.date_resultats - interval '48 hours' then
    raise exception 'Moins de 2 jours avant les résultats : la délibération ne peut plus partir.';
  end if;
  if v_c.lancements >= 3 then
    raise exception 'Les trois lancements de la délibération sont consommés.';
  end if;
  if exists (select 1 from vault.secrets where name = v_nom) then
    raise exception 'Une clé est déjà rangée : la délibération est en cours.';
  end if;
  if p_cle is null or p_cle !~ '^sk-ant-[A-Za-z0-9_-]{20,200}$' then
    raise exception 'Clé refusée.';
  end if;
  if p_version_engagements is null or char_length(p_version_engagements) not between 1 and 40 then
    raise exception 'Les engagements ne sont pas acceptés.';
  end if;
  if p_plafond_usd is null or p_plafond_usd < 0.01 or p_plafond_usd > 10000 then
    raise exception 'Le plafond est un montant en dollars, de 0,01 à 10 000.';
  end if;
  v_pire := public.estimer_pire_cas(p_campagne);
  if v_pire = 0 then
    raise exception 'Aucun dépôt à auditer.';
  end if;
  v_depense := public.depense_audits(p_campagne);
  if v_depense + v_pire > p_plafond_usd then
    raise exception 'Plafond insuffisant : il manque % $.', replace(round(ceil((v_depense + v_pire - p_plafond_usd) * 100) / 100, 2)::text, '.', ',');
  end if;

  insert into public.audit as a (depot_id, jure)
  select d.id, j.jure from public.depot d join public.participation p on p.id = d.participation_id
    cross join (select distinct jure from public.critere) j
  where p.campagne_id = p_campagne and not d.trop_gros
  on conflict (depot_id, jure) do update
    set statut = 'a_envoyer', batch_id = null, resultat = null where a.statut = 'echec';
  insert into public.engagement (campagne_id, compte_id, version) values (p_campagne, p_compte, p_version_engagements);
  update public.campagne set lancements = lancements + 1, plafond_usd = p_plafond_usd, statut = 'deliberation'
    where id = p_campagne;
  -- En dernier : la clé n'est rangée que si tout le reste a réussi.
  perform vault.create_secret(p_cle, v_nom);
  update public.campagne set cle_fin = right(p_cle, 4) where id = p_campagne;
  return jsonb_build_object('cle_fin', right(p_cle, 4), 'lancements', v_c.lancements + 1);
end
$$;

-- La clé du Boss, pour prive (rôle de service seul) : nulle hors délibération ou sans secret.
create function public.lire_cle_boss(p_campagne uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select s.decrypted_secret from vault.decrypted_secrets s
  where s.name = 'cle_boss_' || p_campagne
    and exists (select 1 from public.campagne c where c.id = p_campagne and c.statut = 'deliberation')
$$;

-- Efface la clé du Boss et ses 4 caractères visibles (rôle de service seul) : appelée par cloturer_deliberation et
-- terminer_deliberation (story 4.6). Les autres sorties (deliberation → prete ou expiree, suppression de la campagne) passent
-- par le déclencheur campagne_cle_sortie. Sans effet si aucune clé n'est rangée.
create function public.effacer_cle_boss(p_campagne uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  -- Même verrou que lancer_deliberation : une relance concurrente ne range pas un secret que cet effacement laisserait sans cle_fin.
  perform 1 from public.campagne where id = p_campagne for update;
  delete from vault.secrets where name = 'cle_boss_' || p_campagne;
  update public.campagne set cle_fin = null where id = p_campagne and cle_fin is not null;
end
$$;


-- Audits écrits par prive (story 4.4, AD-5, AD-6) -----------------------------------------------------------------------
-- Rôle de service seul (…_droits.sql) ; chacune verrouille d'abord la ligne campagne (for update), comme lancer_deliberation,
-- et refuse hors deliberation : un audit ne change pas sous une relance, une clôture ou une expiration.

-- Écrit le compte exact du dépôt (count_tokens au lancement, AD-6) et rend trop_gros. Au-delà de 100 000 tokens, le dépôt
-- devient trop_gros pour de bon (un recompte plus petit ne l'efface pas) et ses audits a_envoyer passent en echec ;
-- lancer_deliberation ne recrée ni ne relance jamais l'audit d'un dépôt trop_gros. Rien n'est tronqué.
create function public.ecrire_tokens_exacts(p_depot uuid, p_nb integer)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_statut text;
  v_trop_gros boolean;
begin
  select c.statut into v_statut from public.campagne c join public.participation p on p.campagne_id = c.id
    join public.depot d on d.participation_id = p.id where d.id = p_depot for update of c;
  if not found then
    raise exception 'Dépôt introuvable.' using errcode = 'CT404';
  end if;
  if v_statut <> 'deliberation' then
    raise exception 'La campagne n''est pas en délibération.' using errcode = 'CT409';
  end if;
  if p_nb is null or p_nb < 0 then
    raise exception 'Nombre de tokens refusé.';
  end if;
  update public.depot set nb_tokens_exact = p_nb, trop_gros = trop_gros or p_nb > 100000 where id = p_depot
  returning trop_gros into v_trop_gros;
  if v_trop_gros then
    update public.audit set statut = 'echec' where depot_id = p_depot and statut = 'a_envoyer';
  end if;
  return v_trop_gros;
end
$$;

-- Passe en en_cours, avec l'identifiant de leur lot, ceux des audits donnés qui sont a_envoyer dans une campagne en
-- deliberation et dont le dépôt a son compte exact sans être trop_gros ; les autres sont ignorés. Rend le nombre d'audits
-- passés en_cours. prive appelle donc ecrire_tokens_exacts sur chaque dépôt avant marquer_envoye (AD-6).
-- shortcut: la taille de p_audits n'est pas bornée, prive étant un appelant de confiance ; à borner si l'appelant change.
create function public.marquer_envoye(p_audits uuid[], p_batch_id text)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_nb integer;
begin
  if p_batch_id is null or char_length(p_batch_id) not between 1 and 200 then
    raise exception 'Identifiant de lot refusé.';
  end if;
  perform 1 from public.campagne c join public.participation p on p.campagne_id = c.id
    join public.depot d on d.participation_id = p.id join public.audit a on a.depot_id = d.id
    where a.id = any(p_audits) order by c.id for update of c;
  update public.audit a set statut = 'en_cours', batch_id = p_batch_id
  from public.depot d join public.participation p on p.id = d.participation_id join public.campagne c on c.id = p.campagne_id
  where a.depot_id = d.id and a.id = any(p_audits) and a.statut = 'a_envoyer' and c.statut = 'deliberation'
    and d.nb_tokens_exact is not null and not d.trop_gros;
  get diagnostics v_nb = row_count;
  return v_nb;
end
$$;

-- Enregistre l'issue d'un audit (AD-5 (2)) : p_statut termine ou echec. Rend le reste du plafond (plafond_usd moins la somme
-- des cout_usd de la campagne, tous lancements compris), après écriture. Contrats avec prive (story 4.5) :
-- - p_usage : tableau des tentatives payées, [{ "lot": true|false, "input_tokens", "output_tokens",
--   "cache_creation_input_tokens", "cache_read_input_tokens" }] (entiers ≥ 0, absents ou null = 0, autres clés ignorées), ou
--   null ou []
--   (echec sans appel). Le coût (cout_tokens, moitié prix si lot, écriture de cache au tarif d'une heure) s'ajoute à cout_usd ;
--   les tentatives s'ajoutent à usage et à tentatives. Un audit en echec relancé garde ainsi ce qu'il a déjà coûté.
-- - termine : p_resultat est la sortie du juré (SPECS § 6) plus "modele" et "version_consignes" (textes de 1 à 80 caractères),
--   rangés rognés dans leurs colonnes (ni vides ni faits de blancs seuls). prive retire \u0000 des textes du juré (jsonb le refuse).
--   criteres couvre exactement les critères non calculés du juré dans critere (AD-8 : la note d'un
--   critère calcule vient du scan, depot.note_outillage), chaque note est un entier de 0 à 10 avec au moins une preuve
--   { fichier, ligne, constat } (fichier et constat non vides, ligne entière ≥ 1) ; verdict convaincu ou pas_convaincu ; replique est un texte. Sinon refus, que prive traite
--   en relançant l'audit une fois en appel direct.
-- - echec : p_resultat ignoré ; resultat vide, modele et version_consignes inchangés.
-- - termine est refusé pour l'audit d'un dépôt trop_gros. a_envoyer → termine sans marquer_envoye reste permis (relance
--   directe).
-- Un refus n'écrit rien, pas même le coût de la tentative payée : l'appel suivant pour le même audit porte toutes les
-- tentatives payées depuis la dernière écriture réussie.
-- Pas d'idempotence : chaque appel ajoute son usage, son coût et ses tentatives, même pour un echec rejoué. Ne pas rejouer un
-- appel dont la réponse est perdue sans relire audit.tentatives.
-- shortcut: la taille de p_usage et de p_resultat n'est pas bornée, prive étant un appelant de confiance ; à borner si
-- l'appelant change.
-- shortcut: un repli serveur (fallbacks) vers un autre modèle est compté au tarif d'Opus 5.5 ; à corriger dès qu'un repli est
-- observé (usage portera alors le modèle).
create function public.enregistrer_audit(p_audit uuid, p_statut text, p_resultat jsonb, p_usage jsonb)
returns numeric
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
  v_a public.audit%rowtype;
  v_cout numeric;
begin
  select c.* into v_c from public.campagne c join public.participation p on p.campagne_id = c.id
    join public.depot d on d.participation_id = p.id join public.audit a on a.depot_id = d.id
    where a.id = p_audit for update of c;
  if not found then
    raise exception 'Audit introuvable.' using errcode = 'CT404';
  end if;
  if v_c.statut <> 'deliberation' then
    raise exception 'La campagne n''est pas en délibération.' using errcode = 'CT409';
  end if;
  select * into v_a from public.audit where id = p_audit;
  if v_a.statut = 'termine' then
    raise exception 'Audit déjà terminé.' using errcode = 'CT409';
  end if;
  if p_statut is null or p_statut not in ('termine', 'echec') then
    raise exception 'Statut refusé.';
  end if;
  if p_statut = 'termine' and (select trop_gros from public.depot where id = v_a.depot_id) then
    raise exception 'Dépôt trop gros : l''audit ne se termine pas.' using errcode = 'CT409';
  end if;

  p_usage := coalesce(p_usage, '[]');
  -- Deux tests séparés : jsonb_array_elements lève 22023 sur un non-tableau, et l'ordre d'évaluation d'un or n'est pas garanti.
  if jsonb_typeof(p_usage) <> 'array' then
    raise exception 'Usage mal formé.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_usage) u
    where jsonb_typeof(u) <> 'object' or jsonb_typeof(u -> 'lot') is distinct from 'boolean'
      or exists (select 1 from unnest(array['input_tokens', 'output_tokens', 'cache_creation_input_tokens',
        'cache_read_input_tokens']) k where jsonb_typeof(u -> k) <> 'null'
        and (jsonb_typeof(u -> k) <> 'number' or (u ->> k) !~ '^[0-9]{1,12}$'))) then
    raise exception 'Usage mal formé.';
  end if;
  select coalesce(sum(public.cout_tokens(coalesce((u ->> 'input_tokens')::numeric, 0), coalesce((u ->> 'output_tokens')::numeric, 0),
    coalesce((u ->> 'cache_creation_input_tokens')::numeric, 0), coalesce((u ->> 'cache_read_input_tokens')::numeric, 0),
    (u ->> 'lot')::boolean)), 0) into v_cout
  from jsonb_array_elements(p_usage) u;

  if p_statut = 'termine' and (
    jsonb_typeof(p_resultat) is distinct from 'object'
    or jsonb_typeof(p_resultat -> 'modele') is distinct from 'string'
    or char_length(btrim(p_resultat ->> 'modele', E' \t\r\n\u00a0')) not between 1 and 80
    or jsonb_typeof(p_resultat -> 'version_consignes') is distinct from 'string'
    or char_length(btrim(p_resultat ->> 'version_consignes', E' \t\r\n\u00a0')) not between 1 and 80
    or (p_resultat ->> 'verdict') is distinct from 'convaincu' and (p_resultat ->> 'verdict') is distinct from 'pas_convaincu'
    or jsonb_typeof(p_resultat -> 'verdict') is distinct from 'string'
    or jsonb_typeof(p_resultat -> 'replique') is distinct from 'string'
    or jsonb_typeof(p_resultat -> 'criteres') is distinct from 'array') then
    raise exception 'Résultat mal formé.';
  end if;
  if p_statut = 'termine' and (
    -- Les clés rendues, sans doublon, sont exactement les critères non calculés du juré.
    (select array_agg(e ->> 'cle' order by e ->> 'cle') from jsonb_array_elements(p_resultat -> 'criteres') e)
      is distinct from (select array_agg(cle order by cle) from public.critere where jure = v_a.jure and not calcule)
    or exists (select 1 from jsonb_array_elements(p_resultat -> 'criteres') e
      where jsonb_typeof(e -> 'cle') is distinct from 'string')) then
    raise exception 'Critères du juré refusés.';
  end if;
  if p_statut = 'termine' and exists (
    select 1 from jsonb_array_elements(p_resultat -> 'criteres') e
    where jsonb_typeof(e -> 'note') is distinct from 'number' or (e ->> 'note') !~ '^([0-9]|10)$') then
    raise exception 'Note refusée : un entier de 0 à 10.';
  end if;
  if p_statut = 'termine' and exists (
    select 1 from jsonb_array_elements(p_resultat -> 'criteres') e
    where jsonb_typeof(e -> 'preuves') is distinct from 'array') then
    raise exception 'Note sans preuve.';
  end if;
  -- Ici, chaque preuves est un tableau : jsonb_array_elements ne lève plus 22023.
  if p_statut = 'termine' and exists (
    select 1 from jsonb_array_elements(p_resultat -> 'criteres') e
    where jsonb_array_length(e -> 'preuves') = 0
      or exists (select 1 from jsonb_array_elements(e -> 'preuves') pr
        where jsonb_typeof(pr -> 'fichier') is distinct from 'string' or jsonb_typeof(pr -> 'ligne') is distinct from 'number'
          or (pr ->> 'ligne') !~ '^[1-9][0-9]{0,8}$' or jsonb_typeof(pr -> 'constat') is distinct from 'string'
          or char_length(btrim(pr ->> 'fichier', E' \t\r\n\u00a0')) = 0 or char_length(btrim(pr ->> 'constat', E' \t\r\n\u00a0')) = 0)) then
    raise exception 'Note sans preuve.';
  end if;

  update public.audit set
    statut = p_statut,
    resultat = case when p_statut = 'termine' then p_resultat - 'modele' - 'version_consignes' end,
    modele = case when p_statut = 'termine' then btrim(p_resultat ->> 'modele', E' \t\r\n\u00a0') else modele end,
    version_consignes = case when p_statut = 'termine' then btrim(p_resultat ->> 'version_consignes', E' \t\r\n\u00a0')
      else version_consignes end,
    cout_usd = coalesce(cout_usd, 0) + v_cout,
    usage = case when jsonb_array_length(p_usage) = 0 then usage else coalesce(usage, '[]') || p_usage end,
    tentatives = tentatives + jsonb_array_length(p_usage)
  where id = p_audit;
  return v_c.plafond_usd - (select coalesce(sum(a.cout_usd), 0) from public.audit a join public.depot d on d.id = a.depot_id
    join public.participation p on p.id = d.participation_id where p.campagne_id = v_c.id);
end
$$;


-- Clôture, fin et relance de la délibération (story 4.6, AD-4 (4), AD-5 (3, 4, 5), AD-7) -----------------------------------------

-- La clé ne survit à aucune sortie de deliberation (prete, expiree) ni à la suppression de la campagne (Vault n'a pas de clé
-- étrangère) : le déclencheur couvre tous les chemins, quel que soit l'écrivain. Il remet cle_fin à null avec le passage.
create function public.effacer_cle_sortie()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  delete from vault.secrets where name = 'cle_boss_' || old.id;
  if tg_op = 'DELETE' then
    return old;
  end if;
  new.cle_fin := null;
  return new;
end
$$;
create trigger campagne_cle_sortie before update of statut on public.campagne
  for each row when (old.statut = 'deliberation' and new.statut is distinct from old.statut)
  execute function public.effacer_cle_sortie();
create trigger campagne_cle_suppression before delete on public.campagne
  for each row execute function public.effacer_cle_sortie();

-- Vrai si tous les couples dépôt × juré de la campagne (hors dépôts trop_gros) ont un audit terminé.
create function public.audits_termines(p_campagne uuid)
returns boolean
language sql stable set search_path = ''
as $$
  select not exists (
    select 1 from public.depot d join public.participation p on p.id = d.participation_id
    cross join (select distinct jure from public.critere) j
    where p.campagne_id = p_campagne and not d.trop_gros
      and not exists (select 1 from public.audit a where a.depot_id = d.id and a.jure = j.jure and a.statut = 'termine')
  )
$$;

-- Passe en echec les audits de la campagne qui ne sont ni termine ni déjà echec.
create function public.abandonner_audits(p_campagne uuid)
returns void
language sql set search_path = ''
as $$
  update public.audit a set statut = 'echec' from public.depot d join public.participation p on p.id = d.participation_id
  where a.depot_id = d.id and p.campagne_id = p_campagne and a.statut in ('a_envoyer', 'en_cours')
$$;

-- Clôture de la délibération (rôle de service seul : prive à la fin des audits, le cron au bout de 48 h). Verrouille la
-- campagne (for update). Efface toujours la clé, même hors deliberation (le cron nettoie ainsi une campagne passée à expiree).
-- En deliberation : refuse (CT409) tant qu'un audit est en_cours, les lots se relevant d'abord, sauf p_forcer (cron, clé de
-- plus de 48 h, revérifiée sous le verrou, sinon sans effet) qui les abandonne ; passe en echec les audits a_envoyer ; efface la clé ; pose prete si tous les audits des
-- dépôts non trop_gros sont termine et la campagne non bloquée. Sinon elle reste en deliberation sans clé : le Boss relance
-- ou termine. Rend l'état final de la campagne (null si elle n'existe plus : son secret est effacé quand même).
-- shortcut: p_forcer abandonne un lot encore en_cours sans le relever : ses tokens éventuels ne sont pas comptés dans cout_usd ;
-- à revoir si prive peut relever un lot après la clôture.
create function public.cloturer_deliberation(p_campagne uuid, p_forcer boolean default false)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne for update;
  if not found then
    delete from vault.secrets where name = 'cle_boss_' || p_campagne;
    return null;
  end if;
  if v_c.statut <> 'deliberation' then
    perform public.effacer_cle_boss(p_campagne);
    return v_c.statut;
  end if;
  if not p_forcer and exists (select 1 from public.audit a join public.depot d on d.id = a.depot_id
    join public.participation p on p.id = d.participation_id where p.campagne_id = p_campagne and a.statut = 'en_cours') then
    raise exception 'Des lots sont encore en cours : relève-les d''abord.' using errcode = 'CT409';
  end if;
  -- Forcée, elle ne force rien si la clé a moins de 48 h : le verrou est pris, l'âge se revérifie ici.
  if p_forcer and not exists (select 1 from vault.secrets where name = 'cle_boss_' || p_campagne
    and created_at < now() - interval '48 hours') then
    return v_c.statut;
  end if;
  perform public.abandonner_audits(p_campagne);
  perform public.effacer_cle_boss(p_campagne);
  if v_c.bloquee_le is null and public.audits_termines(p_campagne) then
    update public.campagne set statut = 'prete' where id = p_campagne;
    return 'prete';
  end if;
  return 'deliberation';
end
$$;

-- Fin voulue par le Boss p_compte (rôle de service seul, avec l'id vérifié par la route : comme lancer_deliberation, jamais
-- exposée à authenticated). Campagne en deliberation sans clé (sinon le jury travaille encore : refus), vivante, compte actif.
-- Passe en echec les audits non termine, efface la clé par sécurité, pose prete. Un dépôt dont un audit est en echec n'a pas de
-- score : jamais noté zéro (AD-5 (5)).
-- shortcut: « audit en échec » se lit des audits (statut echec), sans colonne ni vue : l'affichage et le classement viennent à l'epic 5.
create function public.terminer_deliberation(p_compte uuid, p_campagne uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne and boss_id = p_compte for update;
  if not found then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not exists (select 1 from public.compte where id = p_compte and etat = 'actif') then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  -- Échue, elle se termine quand même (sinon aucune issue) ; bloquée, jamais.
  if v_c.bloquee_le is not null then
    raise exception 'Cette campagne est bloquée : la délibération ne se termine plus.';
  end if;
  if v_c.statut <> 'deliberation' then
    raise exception 'La campagne n''est pas en délibération.';
  end if;
  if exists (select 1 from vault.secrets where name = 'cle_boss_' || p_campagne) then
    raise exception 'Le jury travaille encore : la délibération ne se termine pas avant la fin de ses audits.';
  end if;
  perform public.abandonner_audits(p_campagne);
  perform public.effacer_cle_boss(p_campagne);
  update public.campagne set statut = 'prete' where id = p_campagne;
  return 'prete';
end
$$;

-- Cron (rôle de service seul) : clôture, de force, toute clé rangée depuis plus de 48 h ou dont la campagne n'est plus en
-- deliberation. Une campagne en erreur ne bloque pas les suivantes. Rend {cles_cloturees, echecs}, rien d'autre.
-- shortcut: le cron est quotidien (vercel.json) : une clé vit au plus 48 h + 24 h ; à resserrer si la fenêtre doit l'être.
create function public.cloturer_cles_expirees()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
  v_n integer := 0;
  v_e integer := 0;
begin
  -- La CTE materialized filtre les noms avant tout cast en uuid.
  for v_id in
    with noms as materialized (
      select s.name, s.created_at from vault.secrets s
      where s.name ~ '^cle_boss_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    )
    select substr(n.name, 10)::uuid from noms n
    where n.created_at < now() - interval '48 hours'
      or not exists (select 1 from public.campagne c where c.id = substr(n.name, 10)::uuid and c.statut = 'deliberation')
  loop
    begin
      perform public.cloturer_deliberation(v_id, true);
      v_n := v_n + 1;
    exception when others then
      v_e := v_e + 1;
    end;
  end loop;
  return jsonb_build_object('cles_cloturees', v_n, 'echecs', v_e);
end
$$;


-- Suivi de la délibération et e-mail de fin (story 4.7, AD-7, AD-12) ------------------------------------------------------

-- Progression du jury pour l'écran du Boss : audits par statut et coût cumulé (la même somme que depense_audits). Même garde :
-- le Boss de la campagne (42501 sinon), qui ne lit pas audit sous RLS. Rien d'autre ne sort (ni dépôt, ni juré, ni réplique).
create function public.progression_deliberation(p_campagne uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.est_boss(p_campagne) or exists (select 1 from public.campagne where id = p_campagne and statut = 'expiree') then
    raise exception 'Campagne introuvable.' using errcode = '42501';
  end if;
  return (select jsonb_build_object(
      'termines', count(*) filter (where a.statut = 'termine'),
      'en_cours', count(*) filter (where a.statut = 'en_cours'),
      'echecs', count(*) filter (where a.statut = 'echec'),
      'a_envoyer', count(*) filter (where a.statut = 'a_envoyer'),
      'cout_usd', coalesce(sum(a.cout_usd), 0))
    from public.audit a join public.depot d on d.id = a.depot_id join public.participation p on p.id = d.participation_id
    where p.campagne_id = p_campagne);
end
$$;

-- Réservation d'un e-mail du cycle de vie (AD-12) : pose la marque du type demandé et rend ce qu'il faut à l'envoi (adresses lues
-- ici dans auth.users : aucune lecture séparée qui pourrait échouer après la marque) ; null pour tout autre appelant. L'UPDATE ...
-- WHERE ... IS NULL est atomique : de deux constats simultanés, un seul obtient la ligne. Le site n'envoie qu'ensuite (un e-mail
-- perdu plutôt qu'un doublon).
-- 'fin' (story 4.7) : délibération terminée, fin_prevenue_le ; campagne prete non bloquée dont le Boss a une adresse ;
--   rend { slug, titre, email }.
-- 'rappel' (story 6.2) : rappel_prevenu_le ; campagne ouverte, deliberation ou prete non bloquée, dont l'échéance tombe dans moins
--   de 3 jours (pas encore passée) et dont le Boss a une adresse ; rend { slug, titre, email, date_resultats, etape } où etape
--   vaut lancer (ouverte), deliberation, voter (prete, Boss juge sans vote verrouillé) ou publier.
-- 'expiration' (story 6.1) : expiration_prevenue_le ; campagne expiree ; rend { slug, titre, boss, candidats } (adresses, vides si
--   le compte n'a plus d'adresse : la marque est posée quand même, rien ne reste à réserver) ; candidats = participants inscrits
--   hors Boss.
-- Une campagne bloquée n'est jamais réservée : débloquée (story 7.4), elle redevient réservable à son prochain passage, et le Boss reçoit
-- alors l'e-mail attendu (fin, rappel encore dans sa fenêtre) plutôt que de le perdre. Voulu : aucune marque n'est posée pendant le blocage.
create function public.reserver_envoi(p_campagne uuid, p_type text default 'fin')
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v jsonb;
begin
  if p_type = 'fin' then
    update public.campagne set fin_prevenue_le = now()
    where id = p_campagne and statut = 'prete' and fin_prevenue_le is null and bloquee_le is null
      and exists (select 1 from auth.users u where u.id = boss_id and u.email is not null)
    returning jsonb_build_object('slug', slug, 'titre', titre, 'email', (select u.email from auth.users u where u.id = boss_id)) into v;
  elsif p_type = 'rappel' then
    update public.campagne c set rappel_prevenu_le = now()
    where c.id = p_campagne and c.statut in ('ouverte', 'deliberation', 'prete') and c.rappel_prevenu_le is null and c.bloquee_le is null
      and now() <= c.date_resultats and now() > c.date_resultats - interval '3 days'
      and exists (select 1 from auth.users u where u.id = c.boss_id and u.email is not null)
    returning jsonb_build_object('slug', c.slug, 'titre', c.titre, 'email', (select u.email from auth.users u where u.id = c.boss_id),
      'date_resultats', c.date_resultats,
      'etape', case when c.statut = 'ouverte' then 'lancer' when c.statut = 'deliberation' then 'deliberation'
        when c.role_boss = 'juge' and not public.votes_verrouilles(c.id) then 'voter' else 'publier' end) into v;
  elsif p_type = 'expiration' then
    update public.campagne c set expiration_prevenue_le = now()
    where c.id = p_campagne and c.statut = 'expiree' and c.expiration_prevenue_le is null
    returning jsonb_build_object('slug', c.slug, 'titre', c.titre, 'boss', (select u.email from auth.users u where u.id = c.boss_id),
      'candidats', (select coalesce(jsonb_agg(u.email), '[]') from public.participation p join auth.users u on u.id = p.compte_id
        where p.campagne_id = c.id and p.etat = 'inscrit' and p.compte_id is distinct from c.boss_id and u.email is not null)) into v;
  else
    raise exception 'Envoi inconnu.';
  end if;
  return v;
end
$$;

-- Cron : les campagnes prete non bloquées dont le Boss, qui a une adresse, n'est pas prévenu (ids seulement, mêmes conditions que
-- reserver_envoi), que le site réserve une à une.
create function public.fins_a_prevenir()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select c.id from public.campagne c where c.statut = 'prete' and c.fin_prevenue_le is null and c.bloquee_le is null
    and exists (select 1 from auth.users u where u.id = c.boss_id and u.email is not null)
$$;

-- Jugement (epic 5) ------------------------------------------------------------------------------

-- Dépôt noté par le jury (story 5.2, AD-5 (5)) : ni trop gros, et un audit terminé pour chaque juré. Un dépôt dont un audit est en
-- échec n'a pas de score : le vote du Boss juge n'y est pas exigé. Interne : exécutable par aucun rôle.
create function public.depot_note(p_depot uuid)
returns boolean
language sql stable set search_path = ''
as $$
  select exists (select 1 from public.depot d where d.id = p_depot and not d.trop_gros)
    and not exists (select 1 from (select distinct jure from public.critere) j
      where not exists (select 1 from public.audit a where a.depot_id = p_depot and a.jure = j.jure and a.statut = 'termine'))
$$;

-- Votes du Boss juge verrouillés (story 5.2) : verrouiller_votes les pose tous d'un coup, un seul suffit à le savoir. Interne.
create function public.votes_verrouilles(p_campagne uuid)
returns boolean
language sql stable set search_path = ''
as $$
  select exists (select 1 from public.vote_boss v join public.participation p on p.id = v.participation_id
    where p.campagne_id = p_campagne and v.verrouille_le is not null)
$$;

-- Dépôts de la campagne pour son Boss (stories 5.1 et 5.2, AD-9), en deliberation ou prete seulement, sinon 0 ligne (comme pour
-- tout autre compte) : un par dépôt actif d'une participation inscrite. Pour le Boss juge seul, nuls pour le joueur : alertes,
-- disponibilité de l'archive filtrée, dépôt noté par le jury (depot_note : son vote y est exigé au verrouillage), son vote (note,
-- commentaire) et le verrouillage. Alertes d'intégrité regroupées par type, dans l'ordre de première apparition : nombre de
-- fichiers et cinq exemples au plus ({ type, nb, exemples: [{ fichier, ligne? }] }), pour qu'un type répété des centaines de fois
-- n'en cache pas un autre ni n'alourdisse la réponse. Un élément qui n'est pas un objet est ignoré.
-- jury : nul pour le joueur et tant que les votes ne sont pas verrouillés (vote à l'aveugle) ; ensuite, un élément par audit
-- terminé ({ jure, verdict, replique, notes: [{ cle, libelle, note }] }, critères de critere, la note calculée note_outillage
-- pour un critère calculé), jamais les preuves, justifications, points forts, pistes ni la détection de manipulation.
-- repliques (story 5.3, SPECS § 6) : en prete seulement, pour le Boss joueur et pour le Boss juge dont les votes sont verrouillés
-- (nul sinon) ; un élément par audit terminé ({ audit, jure, replique, masquee }), sans note, verdict, preuve ni code.
create function public.depots_du_boss(p_campagne uuid)
returns table (participation_id uuid, depot_id uuid, pseudo text, alerte_manipulation boolean, alertes_integrite jsonb,
  archive_disponible boolean, note_jury boolean, note_boss integer, commentaire_boss text, votes_verrouilles boolean, jury jsonb,
  repliques jsonb)
language sql stable security definer set search_path = ''
as $$
  select p.id, d.id, co.pseudo,
    case when c.role_boss = 'juge' then d.alerte_manipulation end,
    case when c.role_boss = 'juge' then (
      select coalesce(jsonb_agg(jsonb_build_object('type', g.type, 'nb', g.nb, 'exemples', g.exemples) order by g.premier), '[]')
      from (
        select e.a->>'type' as type, count(*) as nb, min(e.n) as premier,
          jsonb_agg(e.a - 'type' order by e.n) filter (where e.r <= 5) as exemples
        from (select x.a, x.n, row_number() over (partition by x.a->>'type' order by x.n) as r
          from jsonb_array_elements(d.alertes_integrite) with ordinality x(a, n) where jsonb_typeof(x.a) = 'object') e
        group by e.a->>'type'
      ) g) end,
    case when c.role_boss = 'juge' then d.chemin_filtre is not null end,
    case when c.role_boss = 'juge' then public.depot_note(d.id) end,
    case when c.role_boss = 'juge' then v.note end,
    case when c.role_boss = 'juge' then v.commentaire end,
    case when c.role_boss = 'juge' then public.votes_verrouilles(c.id) end,
    case when c.role_boss = 'juge' and public.votes_verrouilles(c.id) then (
      select coalesce(jsonb_agg(jsonb_build_object('jure', a.jure, 'verdict', a.resultat ->> 'verdict',
          'replique', a.resultat ->> 'replique',
          'notes', (select coalesce(jsonb_agg(jsonb_build_object('cle', cr.cle, 'libelle', cr.libelle,
              'note', case when cr.calcule then d.note_outillage
                else (select (e ->> 'note')::integer from jsonb_array_elements(a.resultat -> 'criteres') e
                  where e ->> 'cle' = cr.cle limit 1) end) order by cr.poids desc, cr.cle), '[]')
            from public.critere cr where cr.jure = a.jure)) order by a.jure), '[]')
      from public.audit a where a.depot_id = d.id and a.statut = 'termine') end,
    case when c.statut = 'prete' and (c.role_boss = 'joueur' or public.votes_verrouilles(c.id)) then (
      select coalesce(jsonb_agg(jsonb_build_object('audit', a.id, 'jure', a.jure, 'replique', a.resultat ->> 'replique',
        'masquee', a.replique_masquee) order by a.jure), '[]')
      from public.audit a where a.depot_id = d.id and a.statut = 'termine') end
  from public.campagne c
  join public.participation p on p.campagne_id = c.id and p.etat = 'inscrit'
  join public.depot d on d.participation_id = p.id
  left join public.compte co on co.id = p.compte_id
  left join public.vote_boss v on v.participation_id = p.id
  where c.id = p_campagne and c.boss_id = auth.uid() and c.statut in ('deliberation', 'prete')
  order by co.pseudo, d.id
$$;

-- Téléchargement de l'archive filtrée (story 5.1, SPECS § 7, AD-9) : Boss juge de la campagne, compte actif, en deliberation
-- ou prete, campagne vivante ; dépôt actif de cette campagne, d'une participation inscrite, avec une archive filtrée. Journalise
-- (qui, quoi, quand) puis rend le chemin, que le site signe 60 s avec la clé de service. Tout refus : la même erreur CT404,
-- sans rien écrire (pas d'oracle). Verrou de la campagne : pas de trace pour une campagne qui change d'étape au même instant.
-- shortcut: pas de limite de débit (une ligne par appel du Boss juge, qui n'écrit que sa propre trace) ; ajouter un CT429 si le
-- journal grossit anormalement en production.
create function public.journaliser_telechargement(p_campagne uuid, p_depot uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_chemin text;
begin
  select d.chemin_filtre into v_chemin
  from public.campagne c
  join public.participation p on p.campagne_id = c.id and p.etat = 'inscrit'
  join public.depot d on d.participation_id = p.id
  where c.id = p_campagne and d.id = p_depot and c.boss_id = auth.uid() and c.role_boss = 'juge'
    and c.statut in ('deliberation', 'prete') and public.campagne_vivante(c.id)
    and d.chemin_filtre is not null and public.compte_actif()
  for update of c;
  if v_chemin is null then
    raise exception 'Archive introuvable.' using errcode = 'CT404';
  end if;
  insert into public.telechargement (campagne_id, depot_id, compte_id) values (p_campagne, p_depot, auth.uid());
  return v_chemin;
end
$$;

-- Vote du Boss juge (story 5.2, SPECS § 7, AD-9) : note de 0 à 10 et commentaire facultatif (espaces de bord retirés ; vide :
-- aucun) sur le dépôt actif d'une participation inscrite de sa campagne, en deliberation ou prete, campagne vivante, compte
-- actif, tant que ses votes ne sont pas verrouillés. Crée ou remplace la ligne. Verrou de la campagne (for update) : un vote et un
-- verrouillage simultanés se suivent. Rend la note et le commentaire rangés.
-- shortcut: pas de limite de débit (au plus une ligne par inscrit, celles du Boss juge, remplacées sur place).
create function public.voter(p_campagne uuid, p_participation uuid, p_note integer, p_commentaire text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
  v_commentaire text := nullif(btrim(p_commentaire, E' \t\r\n\u00a0'), '');
  v_vote public.vote_boss%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne and boss_id = auth.uid() for update;
  if not found then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if v_c.role_boss <> 'juge' then
    raise exception 'Seul le Boss juge vote.';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est bloquée ou échue : les votes ne changent plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_c.statut not in ('deliberation', 'prete') then
    raise exception 'Le vote est ouvert pendant la délibération seulement.';
  end if;
  if not exists (select 1 from public.participation p join public.depot d on d.participation_id = p.id
    where p.id = p_participation and p.campagne_id = p_campagne and p.etat = 'inscrit') then
    raise exception 'Dépôt introuvable.' using errcode = 'CT404';
  end if;
  if public.votes_verrouilles(p_campagne) then
    raise exception 'Tes votes sont verrouillés : ils ne changent plus.';
  end if;
  if p_note is null or p_note not between 0 and 10 then
    raise exception 'Note refusée : un entier de 0 à 10.';
  end if;
  if char_length(v_commentaire) > 1000 then
    raise exception 'Commentaire trop long : 1 000 caractères au plus.';
  end if;
  insert into public.vote_boss (participation_id, note, commentaire) values (p_participation, p_note, v_commentaire)
  on conflict (participation_id) do update set note = excluded.note, commentaire = excluded.commentaire, vote_le = now()
  returning * into v_vote;
  return jsonb_build_object('note', v_vote.note, 'commentaire', v_vote.commentaire);
end
$$;

-- Verrouillage des votes du Boss juge (story 5.2, SPECS § 7) : campagne prete (le jury a fini), vivante, compte actif, pas déjà
-- verrouillée, un vote pour chaque dépôt noté par le jury (depot_note ; un dépôt sans score n'en exige pas) et au moins un vote.
-- Pose verrouille_le sur tous ses votes d'un coup ; depots_du_boss lui montre ensuite les notes, verdicts et répliques du jury.
-- Mêmes gardes et même verrou que voter. Rend l'instant du verrouillage.
-- shortcut: sans aucun vote (aucun dépôt noté), le verrouillage est refusé ; à trancher avec la publication (story 5.5).
create function public.verrouiller_votes(p_campagne uuid)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne and boss_id = auth.uid() for update;
  if not found then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if v_c.role_boss <> 'juge' then
    raise exception 'Seul le Boss juge vote.';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est bloquée ou échue : les votes ne changent plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_c.statut <> 'prete' then
    raise exception 'Les votes se verrouillent une fois la délibération terminée.';
  end if;
  if public.votes_verrouilles(p_campagne) then
    raise exception 'Tes votes sont déjà verrouillés.';
  end if;
  if exists (select 1 from public.participation p join public.depot d on d.participation_id = p.id
    where p.campagne_id = p_campagne and p.etat = 'inscrit' and public.depot_note(d.id)
      and not exists (select 1 from public.vote_boss v where v.participation_id = p.id)) then
    raise exception 'Il manque un vote : note chaque dépôt noté par le jury avant de verrouiller.';
  end if;
  if not exists (select 1 from public.vote_boss v join public.participation p on p.id = v.participation_id
    where p.campagne_id = p_campagne) then
    raise exception 'Aucun vote à verrouiller.';
  end if;
  update public.vote_boss v set verrouille_le = now() from public.participation p
  where p.id = v.participation_id and p.campagne_id = p_campagne;
  return now();
end
$$;

-- Réglage d'une réplique (story 5.3, SPECS § 6, AD-9) : le Boss masque ou démasque la réplique d'un audit terminé d'un dépôt actif
-- de sa campagne, en prete seulement (le jury a fini), campagne vivante, compte actif ; le Boss juge doit avoir verrouillé ses
-- votes (il ne lit les répliques qu'ensuite), le Boss joueur non. Seul audit.replique_masquee change : ni note, ni verdict, ni
-- régénération. Mêmes verrou et gardes de tête que voter. Rend le nouvel état.
create function public.regler_replique(p_campagne uuid, p_audit uuid, p_masquee boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne and boss_id = auth.uid() for update;
  if not found then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est bloquée ou échue : les répliques ne changent plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_c.statut <> 'prete' then
    raise exception 'Les répliques se relisent une fois la délibération terminée.';
  end if;
  if v_c.role_boss = 'juge' and not public.votes_verrouilles(p_campagne) then
    raise exception 'Verrouille tes votes avant de relire les répliques.';
  end if;
  if p_masquee is null then
    raise exception 'Réglage refusé : masquée ou non.';
  end if;
  update public.audit a set replique_masquee = p_masquee
  from public.depot d join public.participation p on p.id = d.participation_id
  where a.id = p_audit and a.statut = 'termine' and d.id = a.depot_id and p.campagne_id = p_campagne and p.etat = 'inscrit';
  if not found then
    raise exception 'Réplique introuvable.' using errcode = 'CT404';
  end if;
  return p_masquee;
end
$$;

-- Classement (story 5.4, SPECS § 7, AD-8) : calculé à la lecture, aucun score n'est stocké. Un dépôt par participation inscrite avec
-- un dépôt actif. statut : classe, echec (un audit en échec : ni score ni rang), non_note (jury pas fini, dépôt trop gros ou vote
-- manquant), disqualifie (une décision : déduit du classement, plus de rang). Score des agents = Σ poids × note / 10 sur critere (la
-- note du critère calculé vient de depot.note_outillage) ; score final = agents (Boss joueur) ou agents × 2/3 + note du Boss × 10 × 1/3
-- (Boss juge ; le tiers est la constante 1/3 ci-dessous), arrondi à 0,1. rang : partagé à égalité, le départage passe devant (le premier départagé d'abord : l'ordre des décisions du Boss compte). podium :
-- rang 1 à 3 avec trois dépôts classés au moins. a_departager : égalité de score avec un autre dépôt classé, sans départage déjà.
-- notes (story 5.5) : la note de chaque critère d'un dépôt classé ({ cle, libelle, note }, du plus lourd au plus léger), nulle sinon et
-- nulle pour le Boss joueur en prete (AD-9 : il ne voit ni notes ni verdicts ; elles s'ouvrent à la publication) ;
-- elles sont lues une fois (base.criteres, avec le poids) : agents en fait la somme, notes les expose sans le poids.
-- manipulation : alerte du scan ou manipulation_detectee d'un audit terminé, pour le Boss juge seul et en prete seulement (ce qui
-- permet la disqualification) : nulle pour tout autre lecteur et après la publication, la vue étant publique.
-- depot_note et votes_verrouilles y sont recopiés : une vue exécute ses fonctions avec les droits de son lecteur, et ces deux-là
-- n'en ont aucun.
-- Droits (security_invoker = false, comme campagne_phase) : la vue filtre elle-même. En prete, le Boss de la campagne seul, et le
-- Boss juge après verrouillage de ses votes (vote à l'aveugle, story 5.2). Publiée ou archivée (stories 5.5 et 6.3 : l'archivage n'efface que le code, non bloquée) : tout le monde, anon
-- compris, si la campagne est publique ; le Boss et les inscrits seuls si elle est sur invitation (comme campagne_phase).
-- shortcut: la vue calcule toutes les campagnes lisibles avant qu'une route filtre : à restreindre par campagne_id si elles se multiplient.
create view public.classement with (security_invoker = false) as
with base as (
  select c.id as campagne_id, c.slug, c.role_boss, c.statut as statut_campagne, p.id as participation_id,
    coalesce(co.pseudo, 'candidat supprimé') as pseudo, v.note as note_boss, d.id as depot_id, d.note_outillage,
    case when exists (select 1 from public.audit a where a.depot_id = d.id and a.statut = 'echec') then 'echec'
      when not d.trop_gros and (c.role_boss = 'joueur' or v.note is not null) and not exists (select 1 from (select distinct jure from public.critere) j
        where not exists (select 1 from public.audit a where a.depot_id = d.id and a.jure = j.jure and a.statut = 'termine')) then 'classe'
      else 'non_note' end as etat,
    (select coalesce(sum((e ->> 'poids')::integer * (e ->> 'note')::integer), 0) / 10.0 from jsonb_array_elements(n.criteres) e) as agents,
    n.criteres,
    exists (select 1 from public.decision x where x.participation_id = p.id and x.type = 'disqualification') as disqualifie,
    exists (select 1 from public.decision x where x.participation_id = p.id and x.type = 'departage') as departage,
    (select x.decide_le from public.decision x where x.participation_id = p.id and x.type = 'departage') as departage_le,
    (select coalesce(jsonb_agg(jsonb_build_object('type', x.type, 'justification', x.justification) order by x.decide_le, x.type), '[]')
      from public.decision x where x.participation_id = p.id) as decisions,
    case when c.role_boss = 'juge' and c.statut = 'prete' then d.alerte_manipulation or exists (select 1 from public.audit a
      where a.depot_id = d.id and a.statut = 'termine' and a.resultat -> 'manipulation_detectee' ->> 'detectee' = 'true') end as manipulation
  from public.campagne c
  join public.participation p on p.campagne_id = c.id and p.etat = 'inscrit'
  join public.depot d on d.participation_id = p.id
  left join public.compte co on co.id = p.compte_id
  left join public.vote_boss v on v.participation_id = p.id
  cross join lateral (select jsonb_agg(jsonb_build_object('cle', cr.cle, 'libelle', cr.libelle, 'poids', cr.poids,
      'note', case when cr.calcule then d.note_outillage
        else (select (e ->> 'note')::integer from public.audit a, jsonb_array_elements(a.resultat -> 'criteres') e
          where a.depot_id = d.id and a.jure = cr.jure and a.statut = 'termine' and e ->> 'cle' = cr.cle limit 1) end)
      order by cr.poids desc, cr.cle) as criteres from public.critere cr) n
  where (c.statut = 'prete' and c.boss_id = (select auth.uid()) and (c.role_boss = 'joueur' or exists (select 1 from public.vote_boss vb
      join public.participation pv on pv.id = vb.participation_id where pv.campagne_id = c.id and vb.verrouille_le is not null)))
    or (c.statut in ('publiee', 'archivee') and c.bloquee_le is null and (c.visibilite = 'publique' or c.boss_id = (select auth.uid())
      or exists (select 1 from public.participation pi where pi.campagne_id = c.id and pi.compte_id = (select auth.uid()) and pi.etat = 'inscrit')))
), calcule as (
  select b.*, (b.etat = 'classe' and not b.disqualifie) as en_lice,
    case when b.etat = 'classe' then round(case when b.role_boss = 'juge'
      then b.agents * (1 - 1.0 / 3) + b.note_boss * 10 * (1.0 / 3) else b.agents end, 1) end as score
  from base b
), rangs as (
  select k.*,
    case when k.en_lice then rank() over (partition by k.campagne_id, k.en_lice order by k.score desc, k.departage_le asc nulls last) end as rang,
    count(*) filter (where k.en_lice) over (partition by k.campagne_id) as nb_classes,
    k.en_lice and not k.departage
      and count(*) filter (where not k.departage) over (partition by k.campagne_id, k.en_lice, k.score) > 1 as a_departager
  from calcule k
)
select r.campagne_id, r.participation_id, r.pseudo,
  case when r.disqualifie then 'disqualifie' else r.etat end as statut,
  case when r.etat = 'classe' then round(r.agents, 1) end as score_agents, r.score, r.rang,
  coalesce(r.rang <= 3 and r.nb_classes >= 3, false) as podium, r.a_departager, r.departage, r.decisions, r.manipulation,
  r.slug,
  case when r.etat = 'classe' and not (r.role_boss = 'joueur' and r.statut_campagne = 'prete') then (select jsonb_agg(e - 'poids' order by i) from jsonb_array_elements(r.criteres) with ordinality t(e, i)) end as notes
from rangs r;

-- Décision du Boss juge (story 5.4, SPECS § 7, AD-9) : départage d'un dépôt à égalité de score avec un autre dépôt classé, ou
-- disqualification d'un dépôt où une manipulation a été relevée, avec une justification (espaces de bord retirés, 1 à 1 000
-- caractères). Boss juge de la campagne, compte actif, prete, campagne vivante, votes verrouillés (il n'a pas vu le classement avant) ;
-- une décision de chaque type au plus par dépôt. Mêmes verrou et gardes de tête que regler_replique ; la vue classement dit
-- l'égalité et la manipulation. Rend la décision rangée.
-- shortcut: une décision ne se retire pas, même avant la publication ; à ouvrir si le besoin se confirme.
create function public.enregistrer_decision(p_campagne uuid, p_participation uuid, p_type text, p_justification text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
  v_justification text := nullif(btrim(p_justification, E' \t\r\n '), '');
  v_l public.classement%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne and boss_id = auth.uid() for update;
  if not found then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if v_c.role_boss <> 'juge' then
    raise exception 'Seul le Boss juge décide.';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est bloquée ou échue : les décisions ne changent plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_c.statut <> 'prete' then
    raise exception 'On décide une fois la délibération terminée.';
  end if;
  if not public.votes_verrouilles(p_campagne) then
    raise exception 'Verrouille tes votes avant de décider.';
  end if;
  if p_type is null or p_type not in ('departage', 'disqualification') then
    raise exception 'Décision refusée : départage ou disqualification.';
  end if;
  if v_justification is null then
    raise exception 'Justification vide : explique ta décision.';
  end if;
  if char_length(v_justification) > 1000 then
    raise exception 'Justification trop longue : 1 000 caractères au plus.';
  end if;
  select * into v_l from public.classement where campagne_id = p_campagne and participation_id = p_participation;
  if not found then
    raise exception 'Dépôt introuvable.' using errcode = 'CT404';
  end if;
  if exists (select 1 from public.decision where participation_id = p_participation and type = p_type) then
    raise exception 'Cette décision est déjà enregistrée.';
  end if;
  if p_type = 'departage' and not v_l.a_departager then
    raise exception 'Aucune égalité à départager pour ce dépôt.';
  end if;
  if p_type = 'disqualification' and not coalesce(v_l.manipulation, false) then
    raise exception 'Aucune manipulation relevée sur ce dépôt.';
  end if;
  -- clock_timestamp() : now() date le début de transaction, et deux décisions sérialisées par le verrou pourraient s'inverser.
  insert into public.decision (campagne_id, participation_id, type, justification, decide_le)
  values (p_campagne, p_participation, p_type, v_justification, clock_timestamp());
  return jsonb_build_object('type', p_type, 'justification', v_justification);
end
$$;

-- Publication et résultats (story 5.5, SPECS § 7 et § 8, AD-9, AD-12) ---------------------------------------------------------

-- Publication (story 5.5) : le Boss de la campagne (juge ou joueur) fait passer prete à publiee ; la base pose publiee_le seule.
-- Mêmes verrou et gardes de tête que regler_replique : campagne vivante, compte actif ; le Boss juge doit avoir verrouillé ses votes
-- (409 sinon). Irréversible : le classement, les entretiens et les rapports s'ouvrent aux candidats et au public.
-- shortcut: une campagne échue (date des résultats passée) ne se publie plus, comme les répliques et les décisions ; à ouvrir si un
-- Boss en retard se présente.
create function public.publier_campagne(p_campagne uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.campagne%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne and boss_id = auth.uid() for update;
  if not found then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.campagne_vivante(p_campagne) then
    raise exception 'Cette campagne est bloquée ou échue : les résultats ne se publient plus.';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if v_c.statut <> 'prete' then
    raise exception 'On publie une fois la délibération terminée.';
  end if;
  if v_c.role_boss = 'juge' and not public.votes_verrouilles(p_campagne) then
    raise exception 'Verrouille tes votes avant de publier.';
  end if;
  update public.campagne set statut = 'publiee', publiee_le = now() where id = p_campagne;
  return 'publiee';
end
$$;

-- Entretien du candidat (story 5.5, SPECS § 8) : une ligne par participation du lecteur, sur une campagne publiée non bloquée, pour
-- son propre dépôt seulement (aucun Boss, aucun autre candidat : la vue filtre sur auth.uid()). jures : un élément par audit terminé
-- ({ jure, verdict, replique, notes: [{ cle, libelle, note }] }), la réplique nulle si le Boss l'a masquée. Puis le score final et ses
-- composantes (score_agents, note et commentaire du Boss juge) lus du classement, et la demande du candidat.
-- shortcut: la vue s'appuie sur classement, qui calcule toutes les campagnes lisibles du lecteur ; à restreindre si elles se multiplient.
create view public.mon_entretien with (security_invoker = false) as
select c.id as campagne_id, c.slug, c.titre, p.id as participation_id, k.statut, k.score_agents, k.score, k.rang, k.decisions,
  case when c.role_boss = 'juge' then v.note end as note_boss, case when c.role_boss = 'juge' then v.commentaire end as commentaire_boss,
  d.demande,
  (select coalesce(jsonb_agg(jsonb_build_object('jure', a.jure, 'verdict', a.resultat ->> 'verdict',
      'replique', case when a.replique_masquee then null else a.resultat ->> 'replique' end,
      'notes', (select coalesce(jsonb_agg(jsonb_build_object('cle', cr.cle, 'libelle', cr.libelle,
          'note', case when cr.calcule then d.note_outillage
            else (select (e ->> 'note')::integer from jsonb_array_elements(a.resultat -> 'criteres') e where e ->> 'cle' = cr.cle limit 1) end)
          order by cr.poids desc, cr.cle), '[]') from public.critere cr where cr.jure = a.jure)) order by a.jure), '[]')
    from public.audit a where a.depot_id = d.id and a.statut = 'termine') as jures
from public.participation p
join public.campagne c on c.id = p.campagne_id
join public.depot d on d.participation_id = p.id
join public.classement k on k.participation_id = p.id
left join public.vote_boss v on v.participation_id = p.id
where p.compte_id = (select auth.uid()) and p.etat = 'inscrit' and c.statut in ('publiee', 'archivee') and c.bloquee_le is null;

-- Rapport du candidat (story 5.5, SPECS § 8) : mêmes conditions que mon_entretien, le candidat seul pour son dépôt, jamais un Boss.
-- jures : un élément par audit terminé ({ jure, criteres: [{ cle, libelle, poids, note, justification, preuves: [{ fichier, ligne,
-- constat }] }], points_forts, a_ameliorer }) ; le critère calculé a sa note du scan, sans justification ni preuve. Jamais la
-- détection de manipulation ni la réplique.
create view public.rapport with (security_invoker = false) as
select c.id as campagne_id, c.slug, p.id as participation_id,
  (select coalesce(jsonb_agg(jsonb_build_object('jure', a.jure,
      'criteres', (select coalesce(jsonb_agg(jsonb_build_object('cle', cr.cle, 'libelle', cr.libelle, 'poids', cr.poids,
          'note', case when cr.calcule then d.note_outillage else (e.x ->> 'note')::integer end,
          'justification', e.x ->> 'justification', 'preuves', coalesce(e.x -> 'preuves', '[]'::jsonb)) order by cr.poids desc, cr.cle), '[]')
        from public.critere cr
        left join lateral (select x from jsonb_array_elements(a.resultat -> 'criteres') x where x ->> 'cle' = cr.cle limit 1) e on true
        where cr.jure = a.jure),
      'points_forts', coalesce(a.resultat -> 'points_forts', '[]'::jsonb), 'a_ameliorer', coalesce(a.resultat -> 'a_ameliorer', '[]'::jsonb))
      order by a.jure), '[]')
    from public.audit a where a.depot_id = d.id and a.statut = 'termine') as jures
from public.participation p
join public.campagne c on c.id = p.campagne_id
join public.depot d on d.participation_id = p.id
where p.compte_id = (select auth.uid()) and p.etat = 'inscrit' and c.statut in ('publiee', 'archivee') and c.bloquee_le is null;

-- E-mail de résultats (story 5.5, AD-12) : pose resultat_prevenu_le sur chaque participation inscrite, avec un dépôt et une adresse,
-- d'une campagne publiée non bloquée pas encore prévenue, et rend { slug, titre, emails } (adresses lues ici dans auth.users, comme
-- reserver_envoi) ; null s'il n'y a personne à prévenir. L'UPDATE ... IS NULL est atomique : de deux constats simultanés, chaque
-- participation n'est rendue qu'à un seul. Le site n'envoie qu'ensuite (un e-mail perdu plutôt qu'un doublon).
create function public.reserver_resultats(p_campagne uuid)
returns jsonb
language sql security definer set search_path = ''
as $$
  with m as (
    update public.participation p set resultat_prevenu_le = now()
    from public.campagne c
    where c.id = p_campagne and p.campagne_id = c.id and c.statut = 'publiee' and c.bloquee_le is null
      and p.etat = 'inscrit' and p.resultat_prevenu_le is null and exists (select 1 from public.depot d where d.participation_id = p.id)
      and exists (select 1 from auth.users u where u.id = p.compte_id and u.email is not null)
    returning p.compte_id, c.slug, c.titre
  )
  select jsonb_build_object('slug', min(m.slug), 'titre', min(m.titre),
    'emails', jsonb_agg((select u.email from auth.users u where u.id = m.compte_id)))
  from m having count(*) > 0
$$;

-- Cron : les campagnes publiées non bloquées qui ont encore une participation à prévenir (ids seulement, mêmes conditions que
-- reserver_resultats), que le site réserve une à une.
create function public.resultats_a_prevenir()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select c.id from public.campagne c where c.statut = 'publiee' and c.bloquee_le is null
    and exists (select 1 from public.participation p where p.campagne_id = c.id and p.etat = 'inscrit' and p.resultat_prevenu_le is null
      and exists (select 1 from public.depot d where d.participation_id = p.id)
      and exists (select 1 from auth.users u where u.id = p.compte_id and u.email is not null))
$$;


-- Cycle de vie : expiration, rappel et archivage (epic 6, AD-4 (4), AD-11, AD-12) --------------------------------------------------
-- Rôle de service seul (…_droits.sql). Le cron (story 6.1 à 6.3) appelle les fonctions « échues » et efface du bucket les chemins
-- qu'elles rendent (AD-11) ; chaque passage traite 50 campagnes au plus, le reste attend le suivant (le cron est quotidien).

-- Cron : les campagnes qui attendent leur rappel ou leur e-mail d'expiration (ids seulement, mêmes conditions que reserver_envoi),
-- que le site réserve une à une ; 50 au plus par passage.
create function public.rappels_a_prevenir()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select c.id from public.campagne c
  where c.statut in ('ouverte', 'deliberation', 'prete') and c.rappel_prevenu_le is null and c.bloquee_le is null
    and now() <= c.date_resultats and now() > c.date_resultats - interval '3 days'
    and exists (select 1 from auth.users u where u.id = c.boss_id and u.email is not null)
  order by c.date_resultats limit 50
$$;
create function public.expirations_a_prevenir()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select c.id from public.campagne c where c.statut = 'expiree' and c.expiration_prevenue_le is null order by c.date_resultats limit 50
$$;

-- Expire une campagne non publiée (story 6.1, FR31) : brouillon, ouverte, deliberation ou prete deviennent expiree ; la clé du Boss
-- est effacée, les audits en vol abandonnés (comme à la clôture), rien n'est publié. Rend les chemins à effacer du bucket (zips
-- et archives filtrées des dépôts, zips des réceptions) ; null si la campagne n'existe pas ou n'est plus expirable (publiée,
-- archivée, déjà expirée). Ne regarde pas l'échéance : passer_echues la choisit, et la suppression du compte d'un Boss (story 6.4)
-- l'appelle sans attendre. Verrou de la campagne (for update), comme toute écriture sur elle. Les lignes restent : seul le code part.
-- Si le cron échoue à effacer un chemin rendu, objets_abandonnes (story 6.6) le rend le lendemain.
create function public.expirer_campagne(p_campagne uuid)
returns text[]
language plpgsql security definer set search_path = ''
as $$
declare
  v_statut text;
begin
  select statut into v_statut from public.campagne where id = p_campagne for update;
  if not found or v_statut not in ('brouillon', 'ouverte', 'deliberation', 'prete') then
    return null;
  end if;
  perform public.abandonner_audits(p_campagne);
  perform public.effacer_cle_boss(p_campagne);
  update public.campagne set statut = 'expiree' where id = p_campagne;
  return array(
    select c from public.depot d join public.participation p on p.id = d.participation_id
      cross join lateral unnest(public.effacer_archives(d)) c where p.campagne_id = p_campagne
    union
    select r.chemin_stockage from public.reception r join public.participation p on p.id = r.participation_id where p.campagne_id = p_campagne);
end
$$;

-- Cron (stories 6.1 et 6.3) : 'expirer' expire les campagnes non publiées dont date_resultats est passée, 'archiver' archive les
-- publiées depuis plus de 30 jours ; bloquées comprises (échéance et conservation du code ne dépendent pas de la modération, AD-10).
-- 50 au plus, verrouillées d'un coup (une autre transaction en cours les fait attendre au passage suivant). Une campagne en erreur ne
-- bloque pas les suivantes. Rend { n, echecs, chemins } : n campagnes passées, les chemins du bucket que le cron efface.
create function public.passer_echues(p_type text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
  v_chemins text[];
  v_tous text[] := '{}';
  v_n integer := 0;
  v_e integer := 0;
begin
  if p_type not in ('expirer', 'archiver') then
    raise exception 'Type de passage inconnu.';
  end if;
  for v_id in
    select id from public.campagne
    where case p_type
      when 'expirer' then statut in ('brouillon', 'ouverte', 'deliberation', 'prete') and now() > date_resultats
      else statut = 'publiee' and publiee_le < now() - interval '30 days' end
    order by case p_type when 'expirer' then date_resultats else publiee_le end limit 50 for update skip locked
  loop
    begin
      v_chemins := case p_type when 'expirer' then public.expirer_campagne(v_id) else public.archiver_campagne(v_id) end;
      if v_chemins is not null then
        v_n := v_n + 1;
        v_tous := v_tous || v_chemins;
      end if;
    exception when others then
      v_e := v_e + 1;
    end;
  end loop;
  return jsonb_build_object('n', v_n, 'echecs', v_e, 'chemins', to_jsonb(v_tous));
end
$$;

-- Archive une campagne publiée (story 6.3, FR32) : publiee devient archivee et la fonction rend les chemins des zips et archives
-- filtrées de ses dépôts, que l'appelant efface du bucket (AD-11). Pseudos, scores, classement, entretiens et rapports restent
-- lisibles (les vues classement, mon_entretien et rapport lisent aussi archivee). null si la campagne n'est pas publiée.
-- shortcut: les lignes depot gardent leurs chemins, désormais vides de fichier ; à revoir si une page doit dire « code effacé ».
create function public.archiver_campagne(p_campagne uuid)
returns text[]
language plpgsql security definer set search_path = ''
as $$
begin
  perform 1 from public.campagne where id = p_campagne and statut = 'publiee' for update;
  if not found then
    return null;
  end if;
  update public.campagne set statut = 'archivee' where id = p_campagne;
  return array(
    select c from public.depot d join public.participation p on p.id = d.participation_id
      cross join lateral unnest(public.effacer_archives(d)) c where p.campagne_id = p_campagne);
end
$$;


-- Suppression de compte et comptes inactifs (epic 6, stories 6.4 et 6.5, FR5, FR34, AD-11, AD-12) --------------------------------

-- Supprime ce qui dépend d'un compte (story 6.4, § 9 et § 13) et rend les chemins du bucket à effacer ; le site supprime ensuite
-- l'utilisateur Auth (la ligne compte part avec lui, en cascade), ce qui en fait une fonction rejouable : un compte déjà vidé rend '{}'.
-- Rôle de service seul. Toutes les campagnes concernées sont verrouillées (for update) dans l'ordre de leur id, comme toute écriture
-- sur elles : deux suppressions croisées ne s'interbloquent pas, et un audit, une clôture ou une publication en cours attendent.
-- - Boss d'une campagne non publiée : expirer_campagne (les e-mails de la story 6.1 partent par le cron, le Boss n'a plus d'adresse).
--   Toute campagne du Boss perd boss_id (publiée, archivée ou expirée : elle reste lisible, « compte supprimé »).
-- - Participation à une campagne publiée ou archivée avec un dépôt : la ligne reste, compte_id nul, avec ses notes par critère, son
--   score, son rang et ses décisions publiques ; dépôt, audits, vote, réception sont vidés de tout ce qui identifie ou décrit le code
--   (la vue classement l'affiche « candidat supprimé »).
-- - Toute autre participation (campagne non publiée, ou sans dépôt) : supprimée avec dépôt, audits, vote, réception.
-- Un audit en vol disparu est ignoré par prive : enregistrer_audit répond CT404 (ou CT409 si la campagne a expiré), refus sans effet.
-- shortcut: engagement et telechargement gardent leur ligne sans compte (trace d'AD-9, purgée un an après la fin de la campagne par purger_journaux, story 6.6) ;
-- à effacer si la CNIL ou un avis juridique l'exige.
create function public.supprimer_compte(p_compte uuid)
returns text[]
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
  v_chemins text[];
  v_gardees uuid[];
begin
  perform 1 from public.campagne c where c.boss_id = p_compte
    or exists (select 1 from public.participation p where p.campagne_id = c.id and p.compte_id = p_compte)
    order by c.id for update;
  -- Avant toute suppression : les chemins des zips et archives de ses dépôts, et de ses réceptions.
  v_chemins := array(
    select c from public.participation p join public.depot d on d.participation_id = p.id
      cross join lateral unnest(public.effacer_archives(d)) c where p.compte_id = p_compte
    union
    select r.chemin_stockage from public.reception r join public.participation p on p.id = r.participation_id where p.compte_id = p_compte);
  for v_id in select id from public.campagne where boss_id = p_compte order by id loop
    v_chemins := v_chemins || coalesce(public.expirer_campagne(v_id), '{}');
  end loop;
  update public.campagne set boss_id = null where boss_id = p_compte;

  v_gardees := array(
    select p.id from public.participation p join public.campagne c on c.id = p.campagne_id
    where p.compte_id = p_compte and c.statut in ('publiee', 'archivee') and exists (select 1 from public.depot d where d.participation_id = p.id));
  update public.audit a set
    resultat = case when a.resultat is null then null else jsonb_build_object('criteres',
      (select coalesce(jsonb_agg(jsonb_build_object('cle', e -> 'cle', 'note', e -> 'note')), '[]') from jsonb_array_elements(a.resultat -> 'criteres') e)) end
  from public.depot d where d.id = a.depot_id and d.participation_id = any(v_gardees);
  update public.depot set chemin_stockage = null, chemin_filtre = null, sha256 = null, nb_fichiers = 0, fichiers_exclus = '[]', faits = null,
    alerte_manipulation = false, alertes_integrite = '[]', presentation = null, demande = null, droit_declare_le = null
  where participation_id = any(v_gardees);
  update public.vote_boss set commentaire = null where participation_id = any(v_gardees);
  delete from public.reception where participation_id = any(v_gardees);
  update public.participation set compte_id = null where id = any(v_gardees);
  delete from public.participation where compte_id = p_compte;
  return v_chemins;
end
$$;

-- Comptes inactifs (story 6.5, FR34, AD-12) : la dernière connexion est auth.users.last_sign_in_at (créé_le à défaut).
-- shortcut: Auth ne met last_sign_in_at à jour qu'à une connexion, pas au renouvellement d'une session ; une personne qui reste
-- connectée plus de 24 mois sans reconnexion est prévenue puis supprimée : à revoir si les sessions longues se répandent.
-- Réservation de l'e-mail « suppression dans 30 jours » : pose la marque (une fois) d'un compte sans connexion depuis plus de 24 mois et
-- rend son adresse, à qui le site écrit ensuite ; null s'il n'y a rien à envoyer (déjà prévenu, reconnecté, ou sans adresse : la marque
-- est posée quand même, comme reserver_envoi).
create function public.reserver_inactivite(p_compte uuid)
returns text
language sql security definer set search_path = ''
as $$
  with m as (
    update public.compte c set prevenu_inactivite_le = now() from auth.users u
    where c.id = p_compte and u.id = c.id and c.prevenu_inactivite_le is null
      and coalesce(u.last_sign_in_at, u.created_at) < now() - interval '24 months'
    returning u.email)
  select email from m
$$;

-- Cron : les comptes à prévenir (ids seulement, mêmes conditions que reserver_inactivite), 50 au plus par passage, les plus anciens d'abord.
create function public.inactifs_a_prevenir()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select c.id from public.compte c join auth.users u on u.id = c.id
  where c.prevenu_inactivite_le is null and coalesce(u.last_sign_in_at, u.created_at) < now() - interval '24 months'
  order by coalesce(u.last_sign_in_at, u.created_at) limit 50
$$;

-- Cron : les comptes prévenus depuis plus de 30 jours sans connexion depuis la marque (ids seulement ; le site appelle supprimer_compte
-- puis supprime l'utilisateur Auth), 50 au plus par passage. Complément exact de reinitialiser_inactivite.
create function public.inactifs_a_supprimer()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select c.id from public.compte c join auth.users u on u.id = c.id
  where c.prevenu_inactivite_le < now() - interval '30 days' and coalesce(u.last_sign_in_at, c.prevenu_inactivite_le) <= c.prevenu_inactivite_le
  order by c.prevenu_inactivite_le limit 50
$$;

-- Cron : remet la marque à null des comptes qui se sont reconnectés après elle ; rend leur nombre.
create function public.reinitialiser_inactivite()
returns integer
language sql security definer set search_path = ''
as $$
  with m as (
    update public.compte c set prevenu_inactivite_le = null from auth.users u
    where u.id = c.id and u.last_sign_in_at > c.prevenu_inactivite_le returning 1)
  select count(*)::integer from m
$$;


-- Purges (story 6.6, FR35, AD-5 (6), AD-11, § 9) ---------------------------------------------------------------------------------
-- Rôle de service seul. Le cron les appelle chaque jour ; chaque passage est borné, le reste attend le suivant.

-- Limite de débit : efface les lignes de plus de 24 h, de toute empreinte (consommer_debit ne purge que celle qu'il consulte).
-- Rend leur nombre. 10 000 au plus par passage.
create function public.purger_debit()
returns integer
language sql security definer set search_path = ''
as $$
  with m as (
    delete from public.debit where ctid in (select ctid from public.debit where le < now() - interval '24 hours' limit 10000) returning 1)
  select count(*)::integer from m
$$;

-- Journaux d'une campagne terminée depuis plus d'un an : telechargement et engagement. « Terminée » : publiee et archivee comptent
-- depuis publiee_le ; expiree depuis date_resultats (aucune colonne ne date l'expiration : elle suit l'échéance, sauf la suppression du
-- compte d'un Boss, plus tôt, qui ne fait que retarder la purge). Les autres statuts ne sont pas terminés. Rend le nombre de lignes
-- effacées. 5 000 de chaque au plus par passage. Les signalements traités depuis plus d'un an (traite_le, story 7.1) partent aussi.
-- shortcut: une campagne expirée est datée de date_resultats ; à revoir si une colonne expiree_le apparaît.
create function public.purger_journaux()
returns integer
language sql security definer set search_path = ''
as $$
  with fin as (
    select id from public.campagne
    where case when statut in ('publiee', 'archivee') then publiee_le when statut = 'expiree' then date_resultats end < now() - interval '1 year'),
  t as (
    delete from public.telechargement where id in (
      select x.id from public.telechargement x join fin on fin.id = x.campagne_id limit 5000) returning 1),
  e as (
    delete from public.engagement where id in (
      select x.id from public.engagement x join fin on fin.id = x.campagne_id limit 5000) returning 1),
  s as (
    delete from public.signalement where id in (
      select id from public.signalement where etat = 'traite' and traite_le < now() - interval '1 year' limit 5000) returning 1)
  select ((select count(*) from t) + (select count(*) from e) + (select count(*) from s))::integer
$$;

-- Envois abandonnés (AD-11) : refuse toute réception encore en_attente après 3 tentatives ou 24 h (motif CONTROLE_IMPOSSIBLE, comme
-- prive au 4e essai), puis rend les objets du bucket depots âgés de plus de 24 h que ni un dépôt (zip, archive filtrée) d'une
-- campagne ni expirée ni archivée (celles-ci gardent leurs chemins dans depot) ni une réception en attente (zip, archive filtrée en préparation) ne cite : envois sans dépôt confirmé, restes d'un effacement raté,
-- archives de réceptions refusées. Le cron les efface par l'API Storage (storage.objects ne se supprime pas en SQL) ; un objet resté
-- est rendu au passage suivant. Rend { refusees, chemins } : 100 réceptions et 500 chemins au plus par passage.
-- shortcut: une 3e tentative encore en cours à l'instant du passage est refusée avec les autres (accepter_depot la verra abandonnée) ;
-- à revoir si prive allonge ses essais.
create function public.objets_abandonnes()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_n integer := 0;
  v_id uuid;
begin
  for v_id in
    select id from public.reception where statut = 'en_attente' and (tentatives >= 3 or cree_le < now() - interval '24 hours')
    order by cree_le limit 100
  loop
    if public.refuser_reception(v_id, '[{"code": "CONTROLE_IMPOSSIBLE", "message": "Le contrôle de ton archive n''a pas pu se faire. Redépose-la ou écris à support@ybdn.io."}]') is not null then
      v_n := v_n + 1;
    end if;
  end loop;
  return jsonb_build_object('refusees', v_n, 'chemins', to_jsonb(array(
    select o.name from storage.objects o
    where o.bucket_id = 'depots' and o.created_at < now() - interval '24 hours'
      and not exists (select 1 from public.depot d join public.participation pa on pa.id = d.participation_id
        join public.campagne c on c.id = pa.campagne_id
        where o.name in (d.chemin_stockage, d.chemin_filtre) and c.statut not in ('expiree', 'archivee'))
      and not exists (select 1 from public.reception r where r.statut = 'en_attente'
        and o.name in (r.chemin_stockage, regexp_replace(r.chemin_stockage, '\.zip$', '.filtre.zip')))
    order by o.created_at limit 500)));
end
$$;

-- Modération (epic 7, AD-3) ----------------------------------------------------------------------------------------------------
-- Réservées à ybdn : est_admin() est revérifiée ici, jamais seulement dans la route. Messages fixes, renvoyés tels quels en 409.

-- Liste des comptes pour /admin (story 7.2) : filtrés par état et par un morceau de pseudo ou d'e-mail (sans joker, sans casse), la
-- liste d'attente d'abord et dans l'ordre d'arrivée. L'e-mail et la dernière connexion sont dans auth.users.
-- shortcut: 200 lignes au plus, sans pagination (la recherche et le filtre suffisent pour la liste d'attente), à revoir au-delà de quelques milliers de comptes.
create function public.lister_comptes(p_etat text default null, p_recherche text default null)
returns table (id uuid, pseudo text, email text, etat text, cree_le timestamptz, derniere_connexion timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  if p_etat is not null and p_etat not in ('en_attente', 'actif', 'suspendu') then
    raise exception 'État inconnu.';
  end if;
  return query
    select c.id, c.pseudo, u.email::text, c.etat, c.cree_le, u.last_sign_in_at
    from public.compte c join auth.users u on u.id = c.id
    where (p_etat is null or c.etat = p_etat)
      and (coalesce(p_recherche, '') = '' or position(lower(p_recherche) in lower(c.pseudo)) > 0 or position(lower(p_recherche) in lower(u.email)) > 0)
    order by (c.etat = 'en_attente') desc, c.cree_le, c.id
    limit 200;
end
$$;

-- Fait entrer des comptes en liste d'attente (story 7.2, FR38, FR39) : 50 au plus par appel, ceux qui ne sont plus en_attente sont
-- ignorés (un second clic ne fait rien). Chacun passe actif (son pseudo se fige : changer_pseudo ne vaut que pour en_attente), une
-- ligne moderation porte le motif, et entree_prevenue_le est posée ici, avant l'envoi : le site écrit seul à ceux qu'elle rend
-- (id, adresse), un e-mail perdu plutôt qu'un doublon. Rend aussi leurs adresses à l'admin, qui les lit déjà dans lister_comptes.
create function public.faire_entrer(p_comptes uuid[], p_motif text)
returns table (compte uuid, email text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_motif text := btrim(coalesce(p_motif, ''));
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  if coalesce(cardinality(p_comptes), 0) not between 1 and 50 then
    raise exception 'Choisis de 1 à 50 comptes.';
  end if;
  if char_length(v_motif) not between 1 and 500 then
    raise exception 'Le motif fait 1 à 500 caractères.';
  end if;
  -- Verrou dans l'ordre des id : deux admins qui se croisent ne s'interbloquent pas.
  perform 1 from public.compte c where c.id = any(p_comptes) and c.etat = 'en_attente' order by c.id for update;
  return query
    with e as (
      update public.compte c set etat = 'actif', etat_le = now(), entree_prevenue_le = now()
      where c.id = any(p_comptes) and c.etat = 'en_attente' returning c.id),
    m as (
      insert into public.moderation (action, compte_id, motif) select 'entree', e.id, v_motif from e returning 1)
    select e.id, u.email::text from e join auth.users u on u.id = e.id;
end
$$;

-- Suspend un compte actif (story 7.3, FR4, FR31) : il passe suspendu (compte_actif() le refuse alors partout : créer, s'inscrire,
-- déposer…), une ligne moderation porte le motif, et ses campagnes non publiées expirent par expirer_campagne. Ses résultats déjà
-- publiés restent lisibles. Rend l'adresse du compte, que le site écrit ensuite (motif et recours). Les chemins que rend
-- expirer_campagne ne sont pas effacés ici : objets_abandonnes (story 6.6) rend à son prochain passage les objets d'une campagne
-- expirée, et le cron envoie les e-mails de la story 6.1 (expirations_a_prevenir). Verrou du compte puis de chaque campagne, dans l'ordre des id.
-- shortcut: ses participations à des campagnes d'autres Boss restent (il ne peut plus déposer, son dépôt déjà fait est jugé) ; à revoir si ybdn veut le retirer.
create function public.suspendre_compte(p_compte uuid, p_motif text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_motif text := btrim(coalesce(p_motif, ''));
  v_etat text;
  v_id uuid;
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  if char_length(v_motif) not between 1 and 500 then
    raise exception 'Le motif fait 1 à 500 caractères.';
  end if;
  if p_compte = auth.uid() then
    raise exception 'Tu ne peux pas suspendre ton propre compte.';
  end if;
  select etat into v_etat from public.compte where id = p_compte for update;
  if not found then
    raise exception 'Compte introuvable.';
  end if;
  if v_etat <> 'actif' then
    raise exception 'Seul un compte actif se suspend.';
  end if;
  update public.compte set etat = 'suspendu', etat_le = now() where id = p_compte;
  insert into public.moderation (action, compte_id, motif) values ('suspension', p_compte, v_motif);
  for v_id in select id from public.campagne where boss_id = p_compte and statut in ('brouillon', 'ouverte', 'deliberation', 'prete') order by id loop
    perform public.expirer_campagne(v_id);
  end loop;
  return (select email::text from auth.users where id = p_compte);
end
$$;

-- Rétablit un compte suspendu (story 7.3) : il redevient actif, une ligne moderation porte le motif, et la fonction rend son adresse
-- pour l'e-mail de rétablissement. Une campagne expirée à la suspension le reste (expirer_campagne est sans retour).
create function public.retablir_compte(p_compte uuid, p_motif text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_motif text := btrim(coalesce(p_motif, ''));
  v_etat text;
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  if char_length(v_motif) not between 1 and 500 then
    raise exception 'Le motif fait 1 à 500 caractères.';
  end if;
  select etat into v_etat from public.compte where id = p_compte for update;
  if not found then
    raise exception 'Compte introuvable.';
  end if;
  if v_etat <> 'suspendu' then
    raise exception 'Seul un compte suspendu se rétablit.';
  end if;
  update public.compte set etat = 'actif', etat_le = now() where id = p_compte;
  insert into public.moderation (action, compte_id, motif) values ('retablissement', p_compte, v_motif);
  return (select email::text from auth.users where id = p_compte);
end
$$;

-- Campagnes pour /admin/campagnes (story 7.4) : titre, slug, statut, Boss et blocage, rien du code, des audits ni des rapports (AD-3).
-- Filtrées par un morceau de titre, de slug ou de pseudo du Boss (sans joker, sans casse) ; les bloquées d'abord, puis les plus récentes.
-- shortcut: 200 lignes au plus, sans pagination (la recherche suffit à retrouver une campagne signalée), à revoir au-delà de quelques milliers de campagnes.
create function public.lister_campagnes(p_recherche text default null)
returns table (id uuid, slug text, titre text, statut text, boss_pseudo text, bloquee_le timestamptz, motif_blocage text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  return query
    select c.id, c.slug, c.titre, c.statut, coalesce(b.pseudo, 'compte supprimé'), c.bloquee_le, c.motif_blocage
    from public.campagne c left join public.compte b on b.id = c.boss_id
    where coalesce(p_recherche, '') = '' or position(lower(p_recherche) in lower(c.titre)) > 0
      or position(lower(p_recherche) in c.slug) > 0 or position(lower(p_recherche) in lower(coalesce(b.pseudo, ''))) > 0
    order by (c.bloquee_le is not null) desc, c.cree_le desc, c.id
    limit 200;
end
$$;

-- Bloque une campagne (story 7.4, FR37, AD-10) : bloquee_le et motif_blocage sont posés, une ligne moderation porte le motif, et la
-- fonction rend l'adresse du Boss (null si son compte est supprimé : pas d'e-mail), que le site écrit ensuite (motif, recours). Le
-- blocage gèle sans rien détruire : campagne_vivante et la vue publique la refusent, l'échéance court (expirer_campagne s'applique
-- quand même). Refusée pour une campagne expirée (code effacé, déjà invisible : rien à geler) ; publiée et archivée se bloquent
-- (le classement public se retire). Une campagne bloquée en délibération : prive n'envoie plus de lot et clôture sans la rendre prête.
create function public.bloquer_campagne(p_campagne uuid, p_motif text)
returns table (email text, titre text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_motif text := btrim(coalesce(p_motif, ''));
  v_c public.campagne%rowtype;
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  if char_length(v_motif) not between 1 and 500 then
    raise exception 'Le motif fait 1 à 500 caractères.';
  end if;
  select * into v_c from public.campagne where id = p_campagne for update;
  if not found then
    raise exception 'Campagne introuvable.';
  end if;
  if v_c.statut = 'expiree' then
    raise exception 'Une campagne expirée ne se bloque pas.';
  end if;
  if v_c.bloquee_le is not null then
    raise exception 'Cette campagne est déjà bloquée.';
  end if;
  update public.campagne set bloquee_le = now(), motif_blocage = v_motif where id = p_campagne;
  insert into public.moderation (action, campagne_id, motif) values ('blocage', p_campagne, v_motif);
  return query select (select u.email::text from auth.users u where u.id = v_c.boss_id), v_c.titre;
end
$$;

-- Débloque une campagne (story 7.4) : bloquee_le et motif_blocage reviennent à null, sans autre effet (statut, dépôts, audits, clé
-- intacts) ; une ligne moderation porte le motif et la fonction rend l'adresse du Boss. Le Boss relance ou termine alors la
-- délibération. Une campagne bloquée puis expirée par le cron se débloque aussi (elle reste expirée).
create function public.debloquer_campagne(p_campagne uuid, p_motif text)
returns table (email text, titre text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_motif text := btrim(coalesce(p_motif, ''));
  v_c public.campagne%rowtype;
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  if char_length(v_motif) not between 1 and 500 then
    raise exception 'Le motif fait 1 à 500 caractères.';
  end if;
  select * into v_c from public.campagne where id = p_campagne for update;
  if not found then
    raise exception 'Campagne introuvable.';
  end if;
  if v_c.bloquee_le is null then
    raise exception 'Cette campagne n''est pas bloquée.';
  end if;
  update public.campagne set bloquee_le = null, motif_blocage = null where id = p_campagne;
  insert into public.moderation (action, campagne_id, motif) values ('deblocage', p_campagne, v_motif);
  return query select (select u.email::text from auth.users u where u.id = v_c.boss_id), v_c.titre;
end
$$;

-- Motif d'une campagne bloquée, pour sa page (story 7.4) : rendu au Boss et aux inscrits seulement, la fonction revérifie (la vue
-- publique ne montre plus la campagne, et le motif n'est dans aucune vue). Aucune ligne pour tout autre appelant : le 404 reste.
create function public.lire_blocage(p_slug text)
returns table (titre text, motif_blocage text)
language sql stable security definer set search_path = ''
as $$
  select c.titre, c.motif_blocage from public.campagne c
  where c.slug = p_slug and c.bloquee_le is not null and c.statut <> 'expiree'
    and (c.boss_id = auth.uid() or exists (select 1 from public.participation p where p.campagne_id = c.id and p.compte_id = auth.uid() and p.etat = 'inscrit'))
$$;

-- Signalements (story 7.1, FR36) -------------------------------------------------------------------------------------------------

-- Signale une campagne (compte actif, 5 signalements par 24 h et par compte). Elle doit être visible de l'appelant, comme dans
-- campagne_phase : ni brouillon, ni expirée, ni bloquée, et sur invitation seulement pour un inscrit ; sinon le même message fixe
-- d'introuvable (ne révèle rien). Le lien est celui de la page, posé ici. Plusieurs signalements d'une même campagne sont permis :
-- la limite de débit les borne.
create function public.signaler(p_campagne uuid, p_motif text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_motif text := btrim(coalesce(p_motif, ''));
  v_c public.campagne%rowtype;
begin
  select * into v_c from public.campagne where id = p_campagne for update;
  if not found or v_c.statut in ('brouillon', 'expiree') or v_c.bloquee_le is not null
    or (v_c.visibilite = 'invitation'
      and not exists (select 1 from public.participation where campagne_id = p_campagne and compte_id = auth.uid() and etat = 'inscrit')) then
    raise exception 'Campagne introuvable.' using errcode = 'CT404';
  end if;
  if not public.compte_actif() then
    raise exception 'Ton compte n''est pas actif.';
  end if;
  if char_length(v_motif) not between 1 and 500 then
    raise exception 'Le motif fait 1 à 500 caractères.';
  end if;
  if public.consommer_debit(encode(sha256(convert_to(auth.uid()::text || ':compte', 'UTF8')), 'hex'), 'signalement', 5, 86400) > 0 then
    raise exception 'Trop de signalements depuis ton compte. Réessaie plus tard.' using errcode = 'CT429';
  end if;
  insert into public.signalement (auteur_id, campagne_id, lien, motif) values (auth.uid(), p_campagne, '/campagnes/' || v_c.slug, v_motif);
end
$$;

-- Signalements pour /admin/signalements : motif, lien, titre, thème et brief de la campagne (ybdn lit ce qui est signalé même sur une
-- campagne sur invitation, dont le lien répond 404), état et décision, rien du code, des audits ni des rapports (AD-3), ni l'auteur. Les ouverts d'abord, puis les plus récents.
-- shortcut: 200 lignes au plus, sans pagination, à revoir si les signalements traités s'accumulent au point de cacher d'anciens ouverts.
create function public.lister_signalements()
returns table (id uuid, titre text, theme text, brief text, lien text, motif text, etat text, decision text, cree_le timestamptz, traite_le timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  return query
    select s.id, c.titre, c.theme, c.brief, s.lien, s.motif, s.etat, s.decision, s.cree_le, s.traite_le
    from public.signalement s join public.campagne c on c.id = s.campagne_id
    order by (s.etat = 'ouvert') desc, s.cree_le desc, s.id
    limit 200;
end
$$;

-- Traite un signalement ouvert : la décision (1 à 500 caractères) est écrite, il passe traite, et la fonction rend l'adresse de
-- l'auteur pour l'e-mail « suite d'un signalement ». Un second traitement est refusé (un acte de ybdn = un e-mail).
create function public.traiter_signalement(p_signalement uuid, p_decision text)
returns table (email text, titre text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_decision text := btrim(coalesce(p_decision, ''));
  v_s public.signalement%rowtype;
begin
  if not public.est_admin() then
    raise exception 'Réservé à l''administration.';
  end if;
  if char_length(v_decision) not between 1 and 500 then
    raise exception 'La décision fait 1 à 500 caractères.';
  end if;
  select * into v_s from public.signalement where id = p_signalement for update;
  if not found then
    raise exception 'Signalement introuvable.';
  end if;
  if v_s.etat <> 'ouvert' then
    raise exception 'Ce signalement est déjà traité.';
  end if;
  update public.signalement set etat = 'traite', decision = v_decision, traite_le = now() where id = p_signalement;
  return query select (select u.email::text from auth.users u where u.id = v_s.auteur_id), (select c.titre from public.campagne c where c.id = v_s.campagne_id);
end
$$;
