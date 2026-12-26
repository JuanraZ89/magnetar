// The star of the app: what arrives falls along its field lines, what is shared flies away from them. Without the VPN, nothing does.
findLatest("JuanraZ89/magnetar");

const stage = document.querySelector(".stage"), canvas = document.querySelector(".star"), network = document.querySelector(".network");
const control = document.querySelector(".switch"), state = document.querySelector(".state"), down = document.querySelector(".down"), up = document.querySelector(".up");
stars(document.querySelector(".sky"), 260);

let isTied = true, life = 1, turn = 0.4, fall = 0, rise = 0;

function show() {
  control.setAttribute("aria-checked", isTied);
  state.textContent = isTied ? say("Everything goes through it. Turn it off and see.", "Todo va por ella. Apágala y mira.") : say("The VPN dropped. Everything waits until it is back.", "Se ha caído la VPN. Todo espera a que vuelva.");
}

let shown = "";
function showSpeeds() {
  const number = (value) => value.toLocaleString(document.documentElement.lang, { minimumFractionDigits: 1, maximumFractionDigits: 1 });
  const speeds = life < 0.02 ? [0, 0] : [48.9 * life, 8.2 * life];
  const text = speeds.map(number);
  if (text.join() === shown) return;
  shown = text.join();
  down.textContent = say(`${text[0]} MB/s down`, `Baja ${text[0]} MB/s`);
  up.textContent = say(`${text[1]} up`, `Sube ${text[1]}`);
}

/** The magnet leans on its axis, so its poles go round as it turns, like a lighthouse. */
function frameOf([centerX, centerY], unit) {
  const lean = 0.52, camera = 0.3;
  const place = (x, y, z) => {
    const leanX = x * Math.cos(lean) - y * Math.sin(lean), leanY = x * Math.sin(lean) + y * Math.cos(lean);
    const turnX = leanX * Math.cos(turn) + z * Math.sin(turn), turnZ = z * Math.cos(turn) - leanX * Math.sin(turn);
    const sightY = leanY * Math.cos(camera) - turnZ * Math.sin(camera), sightZ = leanY * Math.sin(camera) + turnZ * Math.cos(camera);
    const near = 14 / (14 - sightZ);
    return [centerX + turnX * unit * near, centerY - sightY * unit * near, sightZ];
  };
  /** A point of the field line that reaches `shell` star radii, at an angle from the pole. */
  const field = (shell, longitude, angle) => {
    const reach = shell * Math.sin(angle) ** 2, flat = reach * Math.sin(angle);
    return place(flat * Math.cos(longitude), reach * Math.cos(angle), flat * Math.sin(longitude));
  };
  return { place, field };
}

const particles = (() => {
  const noise = steady(77);
  return Array.from({ length: 190 }, (_, index) => ({ isDown: index < 125, start: noise(), haste: 0.7 + noise() * 0.7, weight: noise(), shell: 2.4 + noise() * 4, longitude: noise() * 2 * Math.PI, isNorth: noise() < 0.5 }));
})();

function draw(time, step) {
  const target = isTied ? 1 : 0;
  life += step ? (target - life) * Math.min(1, step * (isTied ? 2.2 : 3.4)) : isStill.matches ? target - life : 0;
  if (Math.abs(target - life) < 0.004) life = target;
  turn += step * (0.03 + life * 0.24);
  fall += step * life * 0.23;
  rise += step * life * 0.17;
  showSpeeds();

  const { context, width, height } = fit(canvas), isNarrow = innerWidth <= 820;
  const center = isNarrow ? [width / 2, 235] : [width * 0.655, height * 0.43], unit = isNarrow ? Math.min(width * 0.1, 44) : Math.min(width * 0.052, height * 0.088);
  const { place, field } = frameOf(center, unit);
  const glow = mix([92, 104, 138], night.glow, life), counter = mix([104, 92, 118], night.counter, life), dim = 0.42 + life * 0.58;
  const north = place(0, 5, 0), south = place(0, -5, 0), poles = context.createLinearGradient(north[0], north[1], south[0], south[1]);
  for (const [where, color, opacity] of [[0, glow, 1], [0.33, glow, 0.75], [0.67, counter, 0.75], [1, counter, 1]]) poles.addColorStop(where, paint(color, opacity));
  const disc = (radius) => { context.beginPath(); context.arc(...center, radius, 0, 7); };
  const halo = (radius, stops) => {
    const shade = context.createRadialGradient(...center, 0, ...center, radius);
    for (const [where, color, opacity] of stops) shade.addColorStop(where, paint(color, opacity));
    context.fillStyle = shade;
    disc(radius);
    context.fill();
  };

  // Its light on everything around.
  halo(unit * 7.5, [[0, glow, 0.5 * dim], [0.42, glow, 0.12 * dim], [1, glow, 0]]);

  // The field, part of it behind the star and part of it in front.
  const behind = new Path2D(), before = new Path2D();
  for (const [shell, count, offset] of [[2.3, 8, 0], [3.7, 10, 0.3], [5.6, 12, 0.1]]) for (let line = 0; line < count; line++) {
    const longitude = ((line + offset) / count) * 2 * Math.PI, edge = Math.asin(Math.sqrt(1 / shell)), steps = 44;
    let last;
    for (let index = 0; index <= steps; index++) {
      const point = field(shell, longitude, edge + ((Math.PI - 2 * edge) * index) / steps);
      if (last) {
        const path = point[2] < 0 ? behind : before;
        // One stroke for as long as it stays on the same side of the star.
        if (index === 1 || point[2] < 0 !== last[2] < 0) path.moveTo(last[0], last[1]);
        path.lineTo(point[0], point[1]);
      }
      last = point;
    }
  }
  context.lineCap = context.lineJoin = "round";
  const lines = (path, strength) => {
    context.strokeStyle = poles;
    for (const [thick, opacity] of [[7, 0.05], [3.2, 0.13], [1.1, 0.75]]) {
      context.lineWidth = thick;
      context.globalAlpha = opacity * strength * dim;
      context.stroke(path);
    }
    context.globalAlpha = 1;
  };

  // Light out of a pole, soft because it is several cones one inside another.
  const beam = (side, color) => {
    if (life < 0.02) return;
    const tip = place(0, 11 * side, 0), root = place(0, 0.7 * side, 0), across = Math.atan2(tip[1] - root[1], tip[0] - root[0]) + Math.PI / 2;
    const shade = context.createLinearGradient(root[0], root[1], tip[0], tip[1]);
    for (const [where, opacity] of [[0, 0], [0.09, 0.012], [0.17, 0.085], [0.5, 0.024], [1, 0]]) shade.addColorStop(where, paint(color, opacity * life));
    context.fillStyle = shade;
    for (let cone = 1; cone <= 18; cone++) {
      const wide = (unit * 1.15 * cone) / 18, narrow = (unit * 0.2 * cone) / 18, x = Math.cos(across), y = Math.sin(across);
      context.beginPath();
      context.moveTo(root[0] + x * narrow, root[1] + y * narrow);
      context.lineTo(tip[0] + x * wide, tip[1] + y * wide);
      context.lineTo(tip[0] - x * wide, tip[1] - y * wide);
      context.lineTo(root[0] - x * narrow, root[1] - y * narrow);
      context.fill();
    }
  };

  const travellers = (isFront) => {
    for (const { isDown, start, haste, weight, shell, longitude, isNorth } of particles) {
      const way = (start + (isDown ? fall : rise) * haste) % 1, edge = Math.asin(Math.sqrt(1 / shell));
      const at = (part) => {
        // Down: from the far side of the line to the pole, faster and faster. Up: the other way round.
        const near = isDown ? part ** 1.5 : 1 - part ** 0.8, angle = Math.PI / 2 - (Math.PI / 2 - edge) * near;
        return field(shell, longitude, isNorth ? angle : Math.PI - angle);
      };
      const head = at(way), fade = Math.min(1, way * 5) * Math.min(1, (1 - way) * 8) * life;
      // Nothing is seen against something that bright.
      if (fade < 0.02 || head[2] >= 0 !== isFront || Math.hypot(head[0] - center[0], head[1] - center[1]) < unit * 1.08) continue;
      const tail = at(Math.max(0, way - 0.045)), dot = (0.9 + weight * 1.5) * (1 + head[2] * 0.04), color = isDown ? glow : counter;
      context.strokeStyle = paint(color, 0.55 * fade);
      context.lineWidth = dot * 1.1;
      context.beginPath(); context.moveTo(tail[0], tail[1]); context.lineTo(head[0], head[1]); context.stroke();
      context.fillStyle = paint(color, 0.26 * fade);
      context.beginPath(); context.arc(head[0], head[1], dot * 2.6, 0, 7); context.fill();
      context.fillStyle = paint(isDown ? night.ice : night.blush, fade);
      context.beginPath(); context.arc(head[0], head[1], dot, 0, 7); context.fill();
    }
  };

  lines(behind, 0.42);
  if (north[2] < 0) beam(1, glow); else beam(-1, counter);
  travellers(false);

  // The star.
  const breath = 1 + 0.018 * life * Math.sin(time * 2.1), white = [255, 255, 255], ice = mix([168, 178, 200], night.ice, life), heart = mix([198, 205, 220], white, life);
  halo(unit * 2 * breath, [[0.42, heart, 0.85 * dim], [0.55, ice, 0.42 * dim], [0.78, glow, 0.14 * dim], [1, glow, 0]]);
  const surface = context.createRadialGradient(center[0] - unit * 0.12, center[1] - unit * 0.14, 0, center[0] - unit * 0.12, center[1] - unit * 0.14, unit * 1.12);
  for (const [where, color] of [[0, heart], [0.45, heart], [0.82, ice], [1, mix([110, 122, 150], [128, 178, 255], life)]]) surface.addColorStop(where, paint(color));
  context.save();
  disc(unit);
  context.fillStyle = surface;
  context.fill();
  context.clip();
  const noise = steady(41);
  for (let spot = 0; spot < 34; spot++) {
    const tall = noise() * 2 - 1, longitude = noise() * 2 * Math.PI, wide = 0.1 + noise() * 0.2, flat = Math.sqrt(1 - tall * tall), point = place(flat * Math.cos(longitude), tall, flat * Math.sin(longitude));
    if (point[2] <= 0) continue;
    context.fillStyle = paint([107, 163, 255], 0.2 * point[2]);
    context.beginPath(); context.ellipse(point[0], point[1], unit * wide, unit * wide * 0.6, 0, 0, 7); context.fill();
  }
  context.restore();

  lines(before, 0.95);
  if (north[2] >= 0) beam(1, glow); else beam(-1, counter);
  travellers(true);
}

const refresh = animate(stage, draw);
control.addEventListener("click", () => { isTied = !isTied; show(); refresh(); });
addEventListener("languagechange", () => { shown = ""; show(); showSpeeds(); });
network.hidden = false;
show();

// A film in pieces: the ones after the scene being watched arrive first, and now and then another one.
const film = document.querySelector(".pieces"), scene = document.querySelector(".scene");
document.querySelector(".player").hidden = false;
const total = 480, pieces = new Float32Array(total), chance = steady(9);
for (let index = 0; index < total; index++) if (index < 30 || (index > 100 && index < 128) || chance() < 0.1) pieces[index] = 1;
let owed = 0;

function drawPieces(_, step) {
  const { context, width, height } = fit(film), rows = innerWidth <= 820 ? 8 : 6, columns = total / rows, across = width / columns, tall = height / rows;
  const playing = Math.min(total - 1, Math.floor((scene.value / 100) * total));
  owed += step * 34;
  while (owed >= 1) {
    owed -= 1;
    let next = playing;
    if (chance() < 0.16) next = Math.floor(chance() * total);
    while (next < total && pieces[next]) next++;
    if (next < total) pieces[next] = 0.01;
  }
  if (step && pieces.every((part) => part >= 1)) pieces.fill(0);
  // Pieces go down each column and then to the next one, so the film still runs from left to right.
  for (let index = 0; index < total; index++) {
    if (pieces[index] > 0 && pieces[index] < 1) pieces[index] = Math.min(1, pieces[index] + step * 1.8);
    const x = Math.floor(index / rows) * across, y = (index % rows) * tall, isNext = index >= playing && index < playing + 60;
    context.fillStyle = isNext ? "rgb(255 255 255 / .17)" : "rgb(255 255 255 / .07)";
    context.beginPath(); context.roundRect(x + 1.2, y + 1.2, across - 2.4, tall - 2.4, 2.5); context.fill();
    if (pieces[index] <= 0) continue;
    const isFresh = pieces[index] < 1;
    context.fillStyle = isFresh ? paint(mix(night.ice, night.glow, pieces[index]), 0.4 + pieces[index] * 0.6) : paint(night.glow, isNext ? 1 : 0.62);
    context.fill();
  }
}
const refreshPieces = animate(film, drawPieces);
scene.addEventListener("input", refreshPieces);
