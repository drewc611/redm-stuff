const resource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'rs_access';
const post = (name, data = {}) =>
  fetch(`https://${resource}/${name}`, { method: 'POST', body: JSON.stringify(data) }).catch(() => {});

const menu = document.getElementById('menu');
const captions = document.getElementById('captions');
const cues = document.getElementById('cues');
const MAX_CAPTIONS = 3;
let cueMs = 2000;

function applySettings({ settings, colors, cueMs: ms }) {
  cueMs = ms;
  const style = document.documentElement.style;
  style.setProperty('--scale', settings.scale);
  style.setProperty('--bg', settings.background);
  for (const [name, colour] of Object.entries(colors)) style.setProperty(`--${name}`, colour);
  document.body.classList.toggle('still', settings.reducedMotion);
  if (!settings.captions) captions.replaceChildren();
  for (const field of menu.elements) {
    if (!field.name) continue;
    if (field.type === 'checkbox') field.checked = settings[field.name];
    else field.value = settings[field.name];
  }
}

function showCaption({ text, speaker, ms }) {
  const line = document.createElement('div');
  line.className = 'caption';
  if (speaker) {
    const name = document.createElement('b');
    name.textContent = `${speaker}: `;
    line.append(name);
  }
  line.append(text); // a text node, so player-written captions cannot inject markup
  captions.append(line);
  while (captions.children.length > MAX_CAPTIONS) captions.firstChild.remove();
  setTimeout(() => line.remove(), ms);
}

// One element per kind and direction. A repeat refreshes it, so a gunfight does not stack up boxes.
function showCue({ kind, sector, label }) {
  const id = `${kind}-${sector}`;
  let box = document.getElementById(id);
  if (!box) {
    box = document.createElement('div');
    box.id = id;
    box.className = `cue ${kind}`;
    const angle = (sector * Math.PI) / 4;
    const lift = { gunfire: 0, voice: 5, sound: -5 }[kind]; // keeps two kinds in one direction apart
    box.style.left = `${50 + 32 * Math.sin(angle)}%`;
    box.style.top = `${36 - 24 * Math.cos(angle) + lift}%`;
    cues.append(box);
  }
  box.textContent = label;
  clearTimeout(box.timer);
  box.timer = setTimeout(() => box.remove(), cueMs);
}

function readForm() {
  const data = {};
  for (const field of menu.elements) {
    if (!field.name) continue;
    data[field.name] = field.type === 'checkbox' ? field.checked : field.type === 'range' ? Number(field.value) : field.value;
  }
  return data;
}

function close() {
  menu.hidden = true;
  post('close');
}

menu.addEventListener('change', () => post('save', readForm()));
menu.addEventListener('submit', (event) => { event.preventDefault(); close(); });
document.addEventListener('keydown', (event) => { if (event.key === 'Escape' && !menu.hidden) close(); });
document.getElementById('preview').addEventListener('click', () => {
  showCaption({ speaker: 'Stranger', text: 'You look like someone who can handle a horse.', ms: 5000 });
  showCue({ kind: 'gunfire', sector: 7, label: 'Gunfire ahead left' });
  showCue({ kind: 'voice', sector: 6, label: 'Voice left' });
});

const handlers = new Map([
  ['settings', applySettings],
  ['caption', showCaption],
  ['cue', showCue],
  ['open', () => { menu.hidden = false; menu.elements[0].focus(); }],
]);
window.addEventListener('message', ({ data }) => {
  const type = data?.type;
  if (!handlers.has(type)) return;
  const handler = handlers.get(type);
  if (typeof handler === 'function') handler(data);
});
post('ready');
