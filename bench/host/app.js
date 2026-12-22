(() => {
  const top = root();
  const rand = (seed => () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff)(42);

  function tree() {
    let clicks = 0;
    const cells = [];
    for (let i = 0; i < 30; i++) {
      const panel = create(1);
      panel.style(3, 4);
      top.append(panel);
      for (let j = 0; j < 10; j++) {
        const cell = create(2);
        const state = { id: i * 10 + j, value: 0, presses: 0 };
        cell.on(event => { state.presses++; clicks += event.x > 5 ? 2 : 1; state.last = event.type; });
        panel.append(cell);
        cells.push({ cell, state });
      }
    }
    return frame => {
      for (const { cell, state } of cells) {
        state.value = Math.sin(frame * 0.05 + state.id) * 100;
        cell.style(0, state.value);
        cell.style(4, state.presses & 255);
      }
      for (let i = frame % 3; i < cells.length; i += 3) cells[i].cell.text(`cell ${cells[i].state.id}: ${cells[i].state.value.toFixed(1)} (${cells[i].state.presses})`);
      return clicks;
    };
  }

  function list() {
    const ROWS = 3000;
    const table = create(1);
    top.append(table);
    let items = Array.from({ length: ROWS }, (_, i) => ({ id: i, name: `item ${i}`, score: Math.floor(rand() * 1000) }));
    let next = ROWS;
    const mounted = new Map();
    const render = item => ({ key: item.id, text: `${item.name}: ${item.score}`, props: { left: 8, top: item.id * 20, width: 300, height: 20, color: item.score, opacity: 1 } });
    const mount = view => {
      const node = create(3);
      node.props(view.props);
      node.text(view.text);
      node.on(event => { const item = items.find(x => x.id === view.key); if (item) item.score += event.x | 0; });
      table.append(node);
      return { node, view };
    };
    return frame => {
      const changed = new Set();
      for (let i = 0; i < 60; i++) changed.add((frame * 31 + i * 47) % ROWS);
      items = items.map((item, i) => changed.has(i) ? { ...item, score: (item.score * 7 + frame) % 1000 } : item);
      items = items.slice(10);
      for (let i = 0; i < 10; i++) items.push({ id: next, name: `item ${next++}`, score: frame % 1000 });
      const seen = new Set();
      for (const item of items) {
        const view = render(item);
        seen.add(view.key);
        const old = mounted.get(view.key);
        if (!old) { mounted.set(view.key, mount(view)); continue; }
        if (old.view.text !== view.text) old.node.text(view.text);
        for (const name in view.props) if (old.view.props[name] !== view.props[name]) { old.node.props(view.props); break; }
        old.view = view;
      }
      for (const [key, row] of mounted) if (!seen.has(key)) { table.remove(row.node); mounted.delete(key); }
    };
  }

  function rebuild() {
    let presses = 0;
    const component = (depth, index) => {
      const node = create(depth);
      node.style(0, index);
      node.style(3, depth);
      if (depth === 0) {
        node.text(`leaf ${index}`);
        node.on(() => { presses += index; });
        return node;
      }
      for (let i = 0; i < 6; i++) node.append(component(depth - 1, index * 6 + i));
      return node;
    };
    return () => { top.clear(); top.append(component(4, 0)); return presses; };
  }

  function calls() {
    const nodes = Array.from({ length: 100 }, () => { const n = create(1); top.append(n); return n; });
    let presses = 0;
    for (const node of nodes) node.on(event => { presses += event.x; });
    return frame => {
      let sum = 0;
      for (let round = 0; round < 100; round++) for (const node of nodes) {
        node.style(1, node.styleOf(1) + round);
        sum += node.width;
      }
      return sum;
    };
  }

  function images() {
    let shown = [];
    return frame => {
      for (const image of shown) image.lastUse();
      shown = [];
      for (let i = 0; i < 4; i++) {
        const image = loadImage(1 << 20);
        image.style(0, i);
        shown.push(image);
      }
    };
  }

  function idle() {
    let shown = [];
    for (let i = 0; i < 100; i++) shown.push(loadImage(1 << 20));
    let ticks = 0;
    return () => {
      if (shown) for (const image of shown) image.lastUse();
      shown = null;
      return ++ticks;
    };
  }

  return { tree, list, rebuild, calls, images, idle }[scenario]();
})()
