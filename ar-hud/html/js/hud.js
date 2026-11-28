/* ==========================================================================
   ar-hud — NUI logic

   Event driven: no polling loops, no intervals. Every handler compares the
   incoming value with the last one and only then touches the DOM, so a burst
   of unchanged HUD ticks costs a few comparisons and nothing else.
   ========================================================================== */

(() => {
    'use strict';

    const $ = (id) => document.getElementById(id);
    const SVG_NS = 'http://www.w3.org/2000/svg';

    const el = {
        hud: $('hud-container'),
        notes: $('notes'),
        healthValue: $('health-value'),
        healthFill: $('health-fill'),
        health: $('moodle-health'),
        armorValue: $('armor-value'),
        armorFill: $('armor-fill'),
        armor: $('moodle-armor'),
        voice: $('voice-indicator'),
        vehicle: $('vehicle-hud'),
        speedValue: $('speed-value'),
        speedFill: $('speed-bar-fill'),
        fuelBar: $('fuel-bar'),
        fuelNum: $('fuel-percentage'),
        fuel: $('fuel-icon').parentElement,
        lightsIcon: $('lights-icon'),
        engineIcon: $('engine-icon'),
        seatbeltIcon: $('seatbelt-icon'),
        cruiseIcon: $('cruise-icon'),
        siTime: $('si-time'),
        siTs: $('si-ts'),
        siRef: $('si-ref'),
        siWorld: $('si-world'),
        siId: $('si-id')
    };

    const rootStyle = document.documentElement.style;
    const clamp = (v, min, max) => Math.min(max, Math.max(min, v));

    /* ------------------------------------------------------------- helpers */

    // Writes only when the text really changes (textContent assignment that is
    // identical still dirties the layout tree in some cases).
    function setText(node, value) {
        const next = String(value);
        if (node.textContent !== next) node.textContent = next;
    }

    // Same for scaleX: cached per node, so untouched bars are never restyled.
    function setScale(node, value) {
        const v = Math.round(value * 1000) / 1000;
        if (node._x === v) return;
        node._x = v;
        node.style.transform = `scaleX(${v})`;
    }

    function setTip(node, title, hint) {
        const tip = node._tip;
        if (!tip) return;
        setText(tip.title, title);
        setText(tip.hint, hint);
    }

    /* ---------------------------------------------------------------- data */

    // Thresholds: the value at or below which each level (1..4) starts.
    // Stress counts up, so it is queried with 100 - value.
    const STEPS = {
        health:  [75, 50, 25, 10],
        hunger:  [50, 30, 10, 0],
        thirst:  [50, 30, 10, 0],
        stamina: [40, 25, 10, 3],
        oxygen:  [70, 45, 25, 10],
        stress:  [60, 40, 20, 10]
    };

    const TEXT = {
        health:  { names: ['زخم سطحی', 'زخمی', 'زخم شدید', 'در حال مرگ'], hint: 'درمان شو یا برو بیمارستان.', name0: 'سالم', hint0: 'جانت کامل است.' },
        hunger:  { names: ['کمی گرسنه', 'گرسنه', 'خیلی گرسنه', 'بی‌حال از گرسنگی'], hint: 'یه چیزی بخور.', hint4: 'نمی‌تونی بدوی و تیر بزنی؛ یه چیزی بخور.' },
        thirst:  { names: ['کمی تشنه', 'تشنه', 'خیلی تشنه', 'بی‌حال از تشنگی'], hint: 'یه چیزی بنوش.', hint4: 'نمی‌تونی بدوی و تیر بزنی؛ یه چیزی بنوش.' },
        stamina: { names: ['کمی خسته', 'خسته', 'خیلی خسته', 'از پا افتاده'], hint: 'کمی صبر کن تا نفست بیاد.' },
        oxygen:  { names: ['نفس کم', 'کمبود اکسیژن', 'در حال خفگی', 'در حال غرق شدن'], hint: 'سریع برو بالای آب.' },
        stress:  { names: ['کمی مضطرب', 'مضطرب', 'خیلی مضطرب', 'وحشت‌زده'], hint: 'یه جای آروم پیدا کن.' },
        seatbelt: { names: ['کمربند بسته نیست', 'کمربند بسته نیست', 'کمربند بسته نیست', 'کمربند ایمنی را ببندید!'], hint: 'B برای بستن کمربند.' }
    };

    function levelFor(name, value) {
        const steps = STEPS[name];
        if (!steps) return 0;
        let level = 0;
        for (let i = 0; i < steps.length; i++) {
            if (value <= steps[i]) level = i + 1;
        }
        return level;
    }

    const state = {
        health: -1,
        armor: 0,
        hunger: undefined,
        thirst: undefined,
        stamina: undefined,
        stress: undefined,
        inWater: false,
        talking: false,
        voiceRange: 0,
        visible: false,
        layout: null
    };

    const veh = {
        inVehicle: false,
        speed: -1,
        fuel: -1,
        engine: null,
        lights: -1,
        belt: null,
        cruise: null
    };

    /* --------------------------------------------------------------- needs */

    const needs = Object.create(null);

    ['hunger', 'thirst', 'stamina', 'oxygen', 'stress', 'seatbelt'].forEach((name) => {
        const node = $(`moodle-${name}`);
        if (!node) return;

        const tip = node.querySelector('.tip');
        node._tip = { title: tip.querySelector('b'), hint: tip.querySelector('span') };

        const use = node.querySelector('use');
        needs[name] = {
            node,
            use,
            icon: use ? use.getAttribute('href') : '',
            value: node.querySelector('.need-val'),
            bar: node.querySelector('.need-bar i'),
            level: 0,
            val: null,
            bump: 0
        };
    });

    const LEVEL_CLASSES = ['lvl-1', 'lvl-2', 'lvl-3', 'lvl-4'];

    // Replays the wobble even when the class is already on the chip.
    function bump(n) {
        clearTimeout(n.bump);
        n.node.classList.remove('bump');
        void n.node.offsetWidth;
        n.node.classList.add('bump');
        n.bump = setTimeout(() => n.node.classList.remove('bump'), 420);
    }

    function setNeed(name, level, value) {
        const n = needs[name];
        if (!n) return;

        level = clamp(Math.round(level) || 0, 0, 4);
        const val = value === null || value === undefined ? null : Math.round(clamp(value, 0, 100));
        if (n.level === level && n.val === val) return;

        const was = n.level;
        n.level = level;
        n.val = val;

        n.node.classList.remove('bump');
        for (let i = 0; i < LEVEL_CLASSES.length; i++) n.node.classList.remove(LEVEL_CLASSES[i]);
        n.node.classList.toggle('is-on', level > 0);

        if (level === 0) {
            n.node.classList.remove('buckled');
            // Restore the chip's own icon (a hidden chip keeps its identity).
            if (n.use && n.icon) n.use.setAttribute('href', n.icon);
            return;
        }

        n.node.classList.add(`lvl-${level}`);

        if (val !== null && n.value) {
            setText(n.value, val);
            if (n.bar) setScale(n.bar, clamp(val / 100, 0, 1));
        }

        // Seatbelt is an icon-only chip: it uses its own copy and no value text.
        const text = TEXT[name];
        if (text) {
            let hint = text.hint;
            if (level === 4 && text.hint4) hint = text.hint4;
            if (name === 'oxygen' && val !== null && val < 30) hint = text.hint;
            setTip(n.node, text.names[level - 1] || '', hint);
        }

        if (was > 0) bump(n);
    }

    function refreshNeeds() {
        if (state.hunger !== undefined) setNeed('hunger', levelFor('hunger', state.hunger), state.hunger);
        if (state.thirst !== undefined) setNeed('thirst', levelFor('thirst', state.thirst), state.thirst);

        if (state.stress !== undefined) {
            setNeed('stress', levelFor('stress', 100 - state.stress), state.stress);
        } else {
            setNeed('stress', 0, 0);
        }

        if (state.stamina !== undefined) {
            if (state.inWater) {
                setNeed('stamina', 0, state.stamina);
                setNeed('oxygen', levelFor('oxygen', state.stamina), state.stamina);
            } else {
                setNeed('oxygen', 0, state.stamina);
                setNeed('stamina', levelFor('stamina', state.stamina), state.stamina);
            }
        }
    }

    /* -------------------------------------------------------- health/armor */

    function setHealth(value) {
        const v = Math.round(clamp(value, 0, 100));
        if (state.health === v) return;
        state.health = v;

        setText(el.healthValue, v);
        setScale(el.healthFill, v / 100);
        // Drives the gauge's leading-edge glint (left: calc(--x * 100%)).
        el.health.style.setProperty('--x', String(v / 100));
        el.health.classList.toggle('low', v <= 75 && v > 25);
        el.health.classList.toggle('critical', v <= 25);

        const text = TEXT.health;
        const level = levelFor('health', v);
        setTip(el.health, level > 0 ? text.names[level - 1] : text.name0, level > 0 ? text.hint : text.hint0);
    }

    let armorTimer = 0;

    function setArmor(value) {
        const v = Math.round(clamp(value, 0, 100));
        if (state.armor === v) return;
        const prev = state.armor;
        state.armor = v;

        setText(el.armorValue, v);
        setScale(el.armorFill, v / 100);
        el.armor.style.setProperty('--x', String(v / 100));
        setTip(el.armor, 'جلیقه', v > 0 ? `${v}%` : 'بدون جلیقه');

        if (v > 0) {
            clearTimeout(armorTimer);
            armorTimer = 0;
            el.armor.classList.remove('breaking', 'is-empty');
            el.armor.classList.remove('zero');
        } else if (prev > 0) {
            el.armor.classList.remove('zero', 'is-empty');
            el.armor.classList.add('breaking');
            armorTimer = setTimeout(() => {
                el.armor.classList.remove('breaking');
                el.armor.classList.add('zero');
                armorTimer = 0;
            }, 560);
        } else {
            el.armor.classList.add('zero');
        }
    }

    /* ---------------------------------------------------------------- HUD */

    function setTalking(talking) {
        const value = !!talking;
        if (state.talking === value) return;
        state.talking = value;
        el.voice.classList.toggle('talking', value);
    }

    function setVoiceRange(range) {
        const value = clamp(Number(range) || 2, 1, 3);
        if (state.voiceRange === value) return;
        state.voiceRange = value;
        el.voice.classList.remove('range-1', 'range-2', 'range-3');
        el.voice.classList.add(`range-${value}`);
    }

    const NEED_KEYS = ['hunger', 'thirst', 'stamina', 'stress'];

    function updateHUD(data) {
        if (data.health !== undefined) setHealth(data.health);
        if (data.armor !== undefined) setArmor(data.armor);

        let changed = false;
        for (let i = 0; i < 4; i++) {
            const key = NEED_KEYS[i];
            if (data[key] !== undefined) {
                state[key] = Math.round(clamp(data[key], 0, 100));
                changed = true;
            }
        }
        if (data.inWater !== undefined) {
            state.inWater = !!data.inWater;
            changed = true;
        }
        if (changed) refreshNeeds();

        if (data.talking !== undefined) setTalking(data.talking);
        if (data.voiceRange !== undefined) setVoiceRange(data.voiceRange);

        // Player id is only a fallback until the info resource sends its line.
        if (data.playerId !== undefined && !el.siId.textContent) setText(el.siId, data.playerId);
    }

    function updateVehicle(data) {
        if (data.inVehicle !== undefined) {
            const inVehicle = !!data.inVehicle;
            if (veh.inVehicle !== inVehicle) {
                veh.inVehicle = inVehicle;
                el.vehicle.classList.toggle('show', inVehicle);
                if (!inVehicle) {
                    veh.speed = 0;
                    setText(el.speedValue, '0');
                    setScale(el.speedFill, 0);
                }
            }
        }

        if (data.speed !== undefined) {
            const speed = Math.max(0, Math.round(data.speed));
            if (veh.speed !== speed) {
                veh.speed = speed;
                setText(el.speedValue, speed);
                setScale(el.speedFill, clamp(speed / 250, 0, 1));
            }
        }

        if (data.fuel !== undefined) {
            const fuel = Math.round(clamp(data.fuel, 0, 100));
            if (veh.fuel !== fuel) {
                veh.fuel = fuel;
                setText(el.fuelNum, `${fuel}%`);
                setScale(el.fuelBar, fuel / 100);
                el.fuel.classList.toggle('low', fuel <= 20);
            }
        }

        if (data.engineOn !== undefined) {
            const on = !!data.engineOn;
            if (veh.engine !== on) {
                veh.engine = on;
                el.engineIcon.classList.toggle('active', on);
            }
        }

        if (data.lights !== undefined) {
            const lights = Number(data.lights) || 0;
            if (veh.lights !== lights) {
                veh.lights = lights;
                el.lightsIcon.classList.toggle('low-beam', lights === 1);
                el.lightsIcon.classList.toggle('high-beam', lights === 2);
            }
        }

        if (data.seatbelt !== undefined) {
            const on = !!data.seatbelt;
            if (veh.belt !== on) {
                veh.belt = on;
                el.seatbeltIcon.classList.toggle('active', on);
            }
        }

        if (data.cruiseControl !== undefined) {
            const on = !!data.cruiseControl;
            if (veh.cruise !== on) {
                veh.cruise = on;
                el.cruiseIcon.classList.toggle('active', on);
            }
        }
    }

    /* ------------------------------------------------------------ seatbelt */

    let beltTimer = 0;

    function setSeatbelt(level) {
        clearTimeout(beltTimer);
        beltTimer = 0;
        const n = needs.seatbelt;
        if (!n) return;

        n.node.classList.remove('buckled');
        if (n.use && n.icon) n.use.setAttribute('href', n.icon);

        if (!level) {
            n.level = 0;
            n.val = null;
            n.node.classList.remove('is-on', 'bump', 'lvl-1', 'lvl-2', 'lvl-3', 'lvl-4');
            return;
        }
        setNeed('seatbelt', Number(level) || 0, null);
    }

    function seatbeltBuckled() {
        const n = needs.seatbelt;
        if (!n) return;

        clearTimeout(beltTimer);
        n.level = 0;
        n.val = null;
        n.node.classList.remove('bump', 'lvl-1', 'lvl-2', 'lvl-3', 'lvl-4');
        n.node.classList.add('is-on', 'buckled');
        if (n.use) n.use.setAttribute('href', '#i-check');
        setTip(n.node, 'کمربند بسته شد', '');

        beltTimer = setTimeout(() => {
            n.node.classList.remove('is-on', 'buckled');
            if (n.use && n.icon) n.use.setAttribute('href', n.icon);
            n.level = 0;
            beltTimer = 0;
        }, 1000);
    }

    /* --------------------------------------------------------------- notes */

    const MAX_NOTES = 5;

    function noteIcon(kind) {
        const svg = document.createElementNS(SVG_NS, 'svg');
        svg.setAttribute('class', 'ico');
        svg.setAttribute('aria-hidden', 'true');
        const use = document.createElementNS(SVG_NS, 'use');
        use.setAttribute('href', `#i-${kind}`);
        svg.appendChild(use);
        return svg;
    }

    function dropNote(note) {
        clearTimeout(note._life);
        note.remove();
    }

    function showNote(data) {
        const title = String(data.title || '').trim();
        const text = String(data.description || '').trim();
        if (!title && !text) return;

        const kind = data.kind === 'success' || data.kind === 'error' || data.kind === 'warning'
            ? data.kind
            : 'info';

        const note = document.createElement('div');
        note.className = `note ${kind}`;
        note.dir = 'auto';

        const icon = document.createElement('span');
        icon.className = 'note-ico';
        icon.appendChild(noteIcon(kind));

        const body = document.createElement('div');
        body.className = 'note-body';

        // ESX sends everything as "System"; only real titles are shown.
        if (title && text && title.toLowerCase() !== 'system') {
            const head = document.createElement('span');
            head.className = 'note-title';
            head.textContent = title;
            body.appendChild(head);
        }

        const line = document.createElement('span');
        line.className = 'note-text';
        line.textContent = text || title;
        body.appendChild(line);
        note.append(icon, body);

        const life = Math.max(1500, Math.min(15000, Number(data.duration) || 5000));
        note.style.setProperty('--life', `${life}ms`);

        el.notes.appendChild(note);
        while (el.notes.childElementCount > MAX_NOTES) dropNote(el.notes.firstElementChild);

        // Removed by the exit animation. The elapsed-time guard means an
        // overridden / interrupted animation can never cut the toast short;
        // the timer covers the opposite case (no animationend at all).
        note.addEventListener('animationend', (event) => {
            if (event.animationName === 'note-life' && event.elapsedTime * 1000 >= life * 0.9) dropNote(note);
        }, { once: true });
        note._life = setTimeout(() => dropNote(note), life + 500);
    }

    /* ------------------------------------------------------ hover tooltips */

    let hovered = null;

    function hoverAt(x, y) {
        let node = null;
        if (typeof x === 'number' && typeof y === 'number') {
            const hit = document.elementFromPoint(x, y);
            node = hit ? hit.closest('.hoverable') : null;
        }
        if (node === hovered) return;
        if (hovered) hovered.classList.remove('hover');
        hovered = node;
        if (hovered) hovered.classList.add('hover');
    }

    /* -------------------------------------------------------------- layout */

    let resizeRaf = 0;

    function computeLayout() {
        const w = window.innerWidth;
        const h = window.innerHeight;

        rootStyle.setProperty('--s', clamp(h / 1080, 0.6, 2).toFixed(4));

        const layout = state.layout;
        if (!layout) return;

        const num = (v) => {
            const n = Number(v);
            return Number.isFinite(n) ? n : 0;
        };

        rootStyle.setProperty('--map-left', `${Math.round(num(layout.left) * w)}px`);
        rootStyle.setProperty('--map-width', `${Math.round(num(layout.width) * w)}px`);
        rootStyle.setProperty('--map-height', `${Math.round(num(layout.height) * h)}px`);
        rootStyle.setProperty('--map-bottom', `${Math.round(num(layout.bottom) * h)}px`);
        rootStyle.setProperty('--safe-bottom', `${Math.round(num(layout.safeBottom) * h)}px`);
        rootStyle.setProperty('--line-x', num(layout.lineX));
        rootStyle.setProperty('--line-y', num(layout.lineY));
        rootStyle.setProperty('--notify-x', num(layout.notifyX));
        rootStyle.setProperty('--notify-y', num(layout.notifyY));
        rootStyle.setProperty('--notify-size', num(layout.notifySize) || 1);
    }

    window.addEventListener('resize', () => {
        if (resizeRaf) return;
        resizeRaf = requestAnimationFrame(() => {
            resizeRaf = 0;
            computeLayout();
        });
    });

    /* ---------------------------------------------------------------- icons */

    // Phosphor Duotone sources shipped with the resource (html/icons). They are
    // read once at boot and written into the inline sprite, so every icon ends
    // up as one filled duotone shape coloured by the HUD palette through
    // currentColor: no CDN request during gameplay and no per-icon extra
    // element in the markup. If a file cannot be read the symbol keeps the
    // stroke glyph already in index.html, so a slot is never empty or broken.
    const ICONS = {
        'i-heart': 'icons/heart-duotone.svg',
        'i-shield': 'icons/shield-duotone.svg',
        'i-food': 'icons/fork-knife-duotone.svg',
        'i-water': 'icons/drop-duotone.svg',
        'i-bolt': 'icons/lightning-duotone.svg',
        'i-breath': 'icons/wind-duotone.svg',
        'i-stress': 'icons/head-circuit-duotone.svg',
        'i-seatbelt': 'icons/seatbelt-duotone.svg',
        'i-check': 'icons/check-duotone.svg',
        'i-mic': 'icons/microphone-duotone.svg',
        'i-fuel': 'icons/gas-pump-duotone.svg',
        'i-light': 'icons/lightbulb-duotone.svg',
        'i-engine': 'icons/engine-duotone.svg',
        'i-cruise': 'icons/road-horizon-duotone.svg',
        'i-speed': 'icons/speedometer-duotone.svg',
        'i-info': 'icons/info-duotone.svg',
        'i-success': 'icons/check-circle-duotone.svg',
        'i-warning': 'icons/warning-duotone.svg',
        'i-error': 'icons/x-circle-duotone.svg'
    };

    function paintIcon(symbol, text) {
        const body = text
            .replace(/^[\s\S]*?<svg[^>]*>/, '')
            .replace(/<\/svg>[\s\S]*$/, '')
            .replace(/<rect[^>]*fill="none"[^>]*\/?>/g, '');
        if (body.indexOf('<path') === -1) return;

        const box = /viewBox="([^"]+)"/.exec(text);
        symbol.setAttribute('viewBox', box ? box[1] : '0 0 256 256');
        symbol.innerHTML = body;
        // Phosphor duotone is fill based: take the colour from the HUD token
        // and cancel the stroke the fallback glyph inherited from the host.
        symbol.setAttribute('fill', 'currentColor');
        symbol.setAttribute('stroke', 'none');
    }

    function loadIcons() {
        for (const id in ICONS) {
            const symbol = document.getElementById(id);
            if (!symbol) continue;
            fetch(ICONS[id])
                .then((res) => (res.ok ? res.text() : Promise.reject(res.status)))
                .then((text) => paintIcon(symbol, text))
                .catch(() => {});
        }
    }

    /* ---------------------------------------------------------- show / hide */

    let hideTimer = 0;

    function setVisible(show) {
        show = !!show;
        if (state.visible === show) return;
        state.visible = show;
        clearTimeout(hideTimer);
        hideTimer = 0;

        if (show) {
            el.hud.style.display = 'block';
            requestAnimationFrame(() => el.hud.classList.add('visible'));
        } else {
            el.hud.classList.remove('visible');
            hideTimer = setTimeout(() => {
                if (!state.visible) el.hud.style.display = 'none';
                hideTimer = 0;
            }, 220);
        }
    }

    /* ------------------------------------------------------------- events */

    const handlers = {
        showHUD: (data) => setVisible(data.show),
        updateHUD,
        updateVehicle,
        setTalking: (data) => setTalking(data.talking),
        setVoiceRange: (data) => setVoiceRange(data.range),
        notify: showNote,
        setInfo: (data) => {
            setText(el.siTime, data.time || '');
            setText(el.siTs, data.ts || '');
            setText(el.siRef, data.ref || '');
            setText(el.siWorld, data.world === undefined ? '0' : data.world);
            if (data.id !== undefined) setText(el.siId, data.id || '');
        },
        cursorPos: (data) => hoverAt(data.x, data.y),
        seatbelt: (data) => (data.buckled ? seatbeltBuckled() : setSeatbelt(Number(data.level) || 0)),
        growl: (data) => {
            if (!Array.isArray(data.names)) return;
            for (let i = 0; i < data.names.length; i++) {
                const n = needs[data.names[i]];
                if (n && n.node.classList.contains('is-on')) bump(n);
            }
        },
        setLayout: (data) => {
            state.layout = data;
            computeLayout();
        }
    };

    window.addEventListener('message', (event) => {
        const data = event.data;
        if (!data || !data.type) return;
        const handler = handlers[data.type];
        if (handler) handler(data);
    });

    /* --------------------------------------------------------------- boot */

    el.health._tip = { title: el.health.querySelector('.tip b'), hint: el.health.querySelector('.tip span') };
    el.armor._tip = { title: el.armor.querySelector('.tip b'), hint: el.armor.querySelector('.tip span') };
    setTip(el.health, TEXT.health.name0, TEXT.health.hint0);

    computeLayout();
    loadIcons();

    // Ask the client to resend everything sent before this page finished loading.
    if (typeof GetParentResourceName === 'function') {
        fetch(`https://${GetParentResourceName()}/ready`, { method: 'POST', body: '{}' }).catch(() => {});
    }
})();
