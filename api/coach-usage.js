'use strict';

const SUPABASE_URL = 'https://oexwdevhpxakuahzadsl.supabase.co';
const PUBLIC_KEY = process.env.SUPABASE_PUBLISHABLE_KEY || process.env.SUPABASE_ANON_KEY || '';
const TZ = 'America/Chicago';
const STAFF_ROLES = ['owner', 'admin', 'coach'];
const ROLE_RANK = { owner: 0, admin: 1, coach: 2, viewer: 3 };
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function dayKey(date) {
  return new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit' }).format(date);
}

function centralMidnight(day) {
  let d = new Date(day + 'T12:00:00Z');
  for (let i = 0; i < 3; i++) {
    const f = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' });
    const p = Object.fromEntries(f.formatToParts(d).map((x) => [x.type, x.value]));
    const represented = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute, +p.second);
    const desired = Date.parse(day + 'T00:00:00Z');
    d = new Date(d.getTime() + desired - represented);
  }
  return d.toISOString();
}

function period(range, now = new Date()) {
  const today = dayKey(now);
  const date = new Date(today + 'T12:00:00Z');
  const monday = new Date(date);
  monday.setUTCDate(date.getUTCDate() - ((date.getUTCDay() + 6) % 7));
  const shift = (d, n) => {
    const x = new Date(d);
    x.setUTCDate(x.getUTCDate() + n);
    return x.toISOString().slice(0, 10);
  };
  if (range === 'all') return { start: null, end: now.toISOString(), label: 'All saved results' };
  if (range === 'lastweek') return { start: centralMidnight(shift(monday, -7)), end: centralMidnight(shift(monday, 0)), label: 'Last week · Monday–Sunday (Central)' };
  if (range === '30') return { start: centralMidnight(shift(date, -29)), end: now.toISOString(), label: 'Last 30 calendar days (Central)' };
  return { start: centralMidnight(shift(monday, 0)), end: now.toISOString(), label: 'This week · Monday to now (Central)' };
}

function identityMap(identities) {
  const map = new Map();
  for (const row of identities || []) {
    if (!row.user_id) continue;
    map.set(row.user_id, {
      displayName: row.display_name || 'Player',
      username: row.username || '',
      jerseyNumber: row.jersey_number || '',
      position: row.position || '',
      enabled: row.enabled !== false,
      isPlayerIdentity: true,
    });
  }
  return map;
}

function baseRow(playerUserId, identities, snapshotName) {
  const identity = identities.get(playerUserId);
  return {
    profileId: playerUserId,
    playerUserId,
    displayName: identity?.displayName || snapshotName || 'Player',
    username: identity?.username || '',
    jerseyNumber: identity?.jerseyNumber || '',
    position: identity?.position || '',
    enabled: identity ? identity.enabled : true,
    isPlayerIdentity: !!identity,
    attempts: 0,
    perfect: 0,
    partial: 0,
    responseTotal: 0,
    responseCount: 0,
    practice: 0,
    live: 0,
    points: 0,
    lastActive: null,
    days: new Set(),
  };
}

function finishRows(grouped) {
  return [...grouped.values()]
    .map((x) => ({
      profileId: x.profileId,
      playerUserId: x.playerUserId,
      displayName: x.displayName,
      username: x.username,
      jerseyNumber: x.jerseyNumber,
      position: x.position,
      enabled: x.enabled,
      isPlayerIdentity: x.isPlayerIdentity,
      attempts: x.attempts,
      perfect: x.perfect,
      partial: x.partial,
      accuracy: x.attempts ? x.perfect / x.attempts : null,
      averageResponse: x.responseCount ? x.responseTotal / x.responseCount : null,
      practice: x.practice,
      live: x.live,
      points: x.points,
      lastActive: x.lastActive,
      daysPracticed: x.days.size,
    }))
    .sort((a, b) => String(a.displayName).localeCompare(String(b.displayName)) || b.attempts - a.attempts);
}

function aggregate(rows, identities = new Map()) {
  const grouped = new Map();
  for (const [userId] of identities) grouped.set(userId, baseRow(userId, identities));
  for (const row of rows || []) {
    if (!row.player_user_id) continue;
    const time = new Date(row.played_at);
    if (!Number.isFinite(time.getTime())) continue;
    let x = grouped.get(row.player_user_id);
    if (!x) {
      x = baseRow(row.player_user_id, identities, row.player_display_name);
      grouped.set(row.player_user_id, x);
    }
    if (row.player_display_name && !x.isPlayerIdentity) x.displayName = row.player_display_name;
    x.attempts++;
    x.perfect += Number(row.correct_count) === 2 ? 1 : 0;
    x.partial += Number(row.correct_count) === 1 ? 1 : 0;
    const response = Number(row.response_time);
    if (row.response_time != null && Number.isFinite(response) && response >= 0) {
      x.responseTotal += response;
      x.responseCount++;
    }
    x.practice += (row.mode === 'practice' || row.mode === 'learn') ? 1 : 0;
    x.live += row.mode === 'live' ? 1 : 0;
    x.points += Number(row.points) || 0;
    x.days.add(dayKey(time));
    const iso = time.toISOString();
    if (!x.lastActive || iso > x.lastActive) x.lastActive = iso;
  }
  return finishRows(grouped);
}

function mergeUsage(viewRows, dayRows, identities = new Map()) {
  const grouped = new Map();
  for (const [userId] of identities) grouped.set(userId, baseRow(userId, identities));
  for (const row of viewRows || []) {
    if (!row.player_user_id) continue;
    let x = grouped.get(row.player_user_id);
    if (!x) {
      x = baseRow(row.player_user_id, identities, row.display_name);
      grouped.set(row.player_user_id, x);
    }
    if (row.display_name && !x.isPlayerIdentity) x.displayName = row.display_name;
    x.attempts = Number(row.attempts) || 0;
    x.perfect = Number(row.perfect) || 0;
    x.partial = Number(row.partial) || 0;
    x.practice = Number(row.practice) || 0;
    x.live = Number(row.live) || 0;
    x.points = Number(row.points) || 0;
    x.lastActive = row.last_active || null;
    const average = Number(row.average_response);
    if (row.average_response != null && Number.isFinite(average)) {
      x.responseTotal = average;
      x.responseCount = 1;
    }
  }
  for (const row of dayRows || []) {
    if (!row.player_user_id) continue;
    const time = new Date(row.played_at);
    if (!Number.isFinite(time.getTime())) continue;
    let x = grouped.get(row.player_user_id);
    if (!x) {
      x = baseRow(row.player_user_id, identities, row.player_display_name);
      grouped.set(row.player_user_id, x);
    }
    x.days.add(dayKey(time));
  }
  return finishRows(grouped);
}

async function fetchJson(path, headers, params = []) {
  const url = new URL(SUPABASE_URL + path);
  for (const [key, value] of params) url.searchParams.append(key, value);
  const response = await fetch(url, { headers, signal: AbortSignal.timeout(10000) });
  if (!response.ok) throw new Error('Supabase request failed');
  return response.json();
}

async function fetchPaged(path, headers, params) {
  const rows = [];
  const pageSize = 1000;
  for (let offset = 0; offset < 100000; offset += pageSize) {
    const page = await fetchJson(path, headers, [
      ...params,
      ['limit', String(pageSize)],
      ['offset', String(offset)],
    ]);
    if (!Array.isArray(page)) throw new Error('Invalid Supabase response');
    rows.push(...page);
    if (page.length < pageSize) return rows;
  }
  const error = new Error('Too many results for this period. Choose a shorter date range.');
  error.status = 422;
  throw error;
}

async function handler(req, res) {
  res.setHeader('Cache-Control', 'private, no-store, max-age=0');
  res.setHeader('Vary', 'Authorization');
  if (req.method !== 'GET') return res.status(405).json({ error: 'Method not allowed' });
  if (!PUBLIC_KEY) return res.status(500).json({ error: 'Usage service is not configured.' });

  const authorization = req.headers.authorization || '';
  if (!/^Bearer [A-Za-z0-9._~-]+$/.test(authorization)) return res.status(401).json({ error: 'Coach sign-in required' });
  const headers = { apikey: PUBLIC_KEY, Authorization: authorization, Accept: 'application/json' };

  try {
    const auth = await fetch(SUPABASE_URL + '/auth/v1/user', { headers, signal: AbortSignal.timeout(10000) });
    if (!auth.ok) return res.status(401).json({ error: 'Coach session expired. Sign in again.' });
    const user = await auth.json();
    if (!user.id || user.is_anonymous) return res.status(403).json({ error: 'Coach account required' });

    const memberships = await fetchJson('/rest/v1/org_memberships', headers, [
      ['select', 'organization_id,role'],
      ['user_id', 'eq.' + user.id],
    ]);
    const staffMemberships = (Array.isArray(memberships) ? memberships : [])
      .filter((m) => STAFF_ROLES.includes(m.role))
      .sort((a, b) => (ROLE_RANK[a.role] ?? 9) - (ROLE_RANK[b.role] ?? 9));
    // Pigskin admins hold no staff membership in client programs, but they
    // may view a program's usage while demoing it. The check uses the
    // caller's own JWT against the pigskin_admins table (RLS lets an admin
    // read only their own row), so no service key is involved here.
    let isPigskinAdmin = false;
    try {
      const adminRows = await fetchJson('/rest/v1/pigskin_admins', headers, [
        ['select', 'user_id'],
        ['user_id', 'eq.' + user.id],
      ]);
      isPigskinAdmin = Array.isArray(adminRows) && adminRows.length > 0;
    } catch {
      isPigskinAdmin = false;
    }
    const requestedOrg = req.query?.organization_id;
    if (requestedOrg && !UUID_RE.test(requestedOrg)) return res.status(400).json({ error: 'Invalid organization.' });
    const membership = requestedOrg
      ? staffMemberships.find((m) => m.organization_id === requestedOrg)
      : staffMemberships[0];
    if (!membership && !(isPigskinAdmin && requestedOrg)) return res.status(403).json({ error: 'Coach account required' });
    const organizationId = membership ? membership.organization_id : requestedOrg;

    const range = ['week', 'lastweek', '30', 'all'].includes(req.query?.range) ? req.query.range : 'week';
    const dates = period(range);
    const identityRows = await fetchJson('/rest/v1/player_identities', headers, [
      ['select', 'user_id,display_name,username,jersey_number,position,enabled'],
      ['organization_id', 'eq.' + organizationId],
      ['app', 'eq.qb'],
      ['order', 'display_name.asc'],
    ]);
    const identities = identityMap(Array.isArray(identityRows) ? identityRows : []);

    let rows;
    if (range === 'all') {
      const viewRows = await fetchJson('/rest/v1/qb_player_usage', headers, [
        ['select', 'organization_id,player_user_id,display_name,attempts,perfect,partial,average_response,points,practice,live,last_active'],
        ['organization_id', 'eq.' + organizationId],
      ]);
      const dayRows = await fetchPaged('/rest/v1/qb_results', headers, [
        ['select', 'player_user_id,player_display_name,played_at'],
        ['organization_id', 'eq.' + organizationId],
        ['order', 'played_at.desc,id.desc'],
      ]);
      rows = mergeUsage(Array.isArray(viewRows) ? viewRows : [], dayRows, identities);
    } else {
      const params = [
        ['select', 'player_user_id,player_display_name,mode,correct_count,response_time,points,played_at'],
        ['organization_id', 'eq.' + organizationId],
        ['order', 'played_at.desc,id.desc'],
      ];
      if (dates.start) params.push(['played_at', 'gte.' + dates.start]);
      params.push(['played_at', (range === 'lastweek' ? 'lt.' : 'lte.') + dates.end]);
      const resultRows = await fetchPaged('/rest/v1/qb_results', headers, params);
      rows = aggregate(resultRows, identities);
    }

    return res.status(200).json({
      rows,
      organizationId,
      period: dates.label,
      from: dates.start,
      to: dates.end,
      updatedAt: new Date().toISOString(),
    });
  } catch (e) {
    if (e.status === 422) return res.status(422).json({ error: e.message });
    return res.status(502).json({ error: 'Usage could not be loaded. Try Refresh.' });
  }
}

module.exports = handler;
module.exports.aggregate = aggregate;
module.exports.mergeUsage = mergeUsage;
module.exports.period = period;
