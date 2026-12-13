const palette = ["#4bc5fa","#837afa","#f885aa","#ffab63","#45d6b3","#e5c966","#bd82ef","#6396ff","#66d6df","#f57670"];
export const color = i => i < 0 ? "#8491a8" : palette[i % palette.length];
const turn = 2 * Math.PI;
const motion = matchMedia("(prefers-reduced-motion: reduce)");
export class Chart {
  constructor(canvas, hub, hover, open) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d");
    this.hub = hub;
    this.arcs = [];
    this.levels = 5;
    this.focus = new Set();
    this.queued = new Set();
    this.resize = new ResizeObserver(() => this.fit());
    this.resize.observe(canvas);
    canvas.onpointermove = e => {
      if (e.pointerType === "touch") return;
      const id = this.hit(e);
      canvas.style.cursor = id == null ? "" : "pointer";
      hover(id);
    };
    canvas.onpointerleave = () => hover(null);
    canvas.onclick = e => {
      const id = this.hit(e);
      if (id != null) open(id);
    };
    this.fit();
  }
  fit() {
    const {width, height} = this.canvas.getBoundingClientRect();
    const scale = Math.min(devicePixelRatio, 2);
    this.canvas.width = width * scale;
    this.canvas.height = height * scale;
    this.ctx.setTransform(scale,0,0,scale,width*scale/2,height*scale/2);
    this.radius = Math.max(1, Math.min(width, height) / 2 - 10);
    this.hole = Math.min(0.43, Math.max(0.306, 57 / this.radius));
    this.hub.style.width = Math.floor(this.radius * this.hole * 1.93) + "px";
    this.draw();
  }
  hit(e) {
    const b = this.canvas.getBoundingClientRect();
    const x = e.clientX - b.left - b.width/2, y = e.clientY - b.top - b.height/2;
    const radius = Math.hypot(x,y)/this.radius;
    if (radius < this.hole || radius > 1) return null;
    const depth = Math.floor((radius-this.hole)/(1-this.hole)*this.levels);
    const angle = (Math.atan2(x,-y)/turn + 1) % 1;
    return this.arcs.find(a => a.depth === depth && a.start <= angle && angle < a.end)?.id;
  }
  highlight(ids) {
    this.focus = new Set(ids);
    this.draw();
  }
  update(view, levels) {
    cancelAnimationFrame(this.animation);
    const old = this.arcs;
    const oldLevels = this.levels;
    const origin = old.find(a => a.id === view.root.id);
    const reverse = view.arcs.find(a => a.id === this.folder);
    const base = origin || reverse;
    const next = view.arcs;
    const running = view.scanning;
    const unchanged = this.folder === view.root.id && this.size === view.root.size && old.length === next.length;
    this.size = view.root.size;
    this.folder = view.root.id;
    this.focus.clear();
    this.levels = running ? levels : Math.max(1, ...next.map(a => a.depth + 1));
    const finalLevels = this.levels;
    const duration = motion.matches || unchanged ? 0 : base ? 430 : running ? 175 : 320;
    const from = new Map(old.map(a => [a.id,a]));
    const anchors = Array(levels + 1).fill(0);
    const starts = next.map(a => {
      const prior = from.get(a.id) || {start:anchors[a.depth],end:anchors[a.depth]};
      anchors[a.depth] = prior.end;
      anchors[a.depth+1] = prior.start;
      return prior;
    });
    const time = performance.now();
    const frame = now => {
      const t = duration ? Math.max(0, Math.min(1,(now-time)/duration)) : 1;
      const p = t*t*(3-2*t);
      if (t >= 1) {
        this.arcs = next;
        this.levels = finalLevels;
        this.draw();
        return;
      }
      if (base) {
        const zoom = origin ? p : 1-p;
        const outer = origin ? old : next;
        const inner = origin ? next : old;
        const offset = base.start * (1-zoom), span = (base.end-base.start)*(1-zoom)+zoom;
        this.arcs = zoom < 0.3 ? outer : inner;
        this.levels = origin ? oldLevels : finalLevels;
        this.draw(outer, Math.max(0,1-zoom*4));
        this.paint({...base,start:offset,end:offset+span}, 1-zoom, -base.depth*zoom);
        this.levels = origin ? finalLevels : oldLevels;
        for (const a of inner) this.paint({...a, start:offset+a.start*span, end:offset+a.end*span}, Math.min(1,zoom*3), (base.depth+1)*(1-zoom));
      } else if (running) {
        this.arcs = next.map((a,i) => ({...a,start:a.start*p+starts[i].start*(1-p),end:a.end*p+starts[i].end*(1-p)}));
        this.draw();
      } else {
        this.arcs = next.map(a => ({...a, start:a.start*p, end:a.end*p}));
        this.draw(this.arcs, Math.min(1,p*4));
      }
      this.animation = requestAnimationFrame(frame);
    };
    frame(time);
  }
  draw(arcs = this.arcs, alpha = 1) {
    const ctx = this.ctx;
    const r = this.radius;
    ctx.clearRect(-r-2,-r-2,2*r+4,2*r+4);
    ctx.setLineDash([]);
    const step = r*(1-this.hole)/this.levels;
    ctx.lineWidth = Math.max(1,step-2.4);
    ctx.strokeStyle = "#1b202c";
    for (let i=0;i<this.levels;i++) {
      ctx.beginPath();
      ctx.arc(0,0,r*this.hole+step*(i+0.5),0,turn);
      ctx.stroke();
    }
    for (const arc of arcs) this.paint(arc,alpha,0);
  }
  paint(a, alpha, shift) {
    const step = this.radius*(1-this.hole)/this.levels;
    const r = this.radius*this.hole + step*(a.depth+0.5+shift);
    const width = Math.min(step-2.3,2*(this.radius-r));
    if (width < 0.5 || a.end <= a.start || alpha <= 0) return;
    const ctx = this.ctx;
    const gap = Math.min((a.end-a.start)*0.14,1.05/(turn*r));
    const queued = this.queued.has(a.id);
    const active = this.focus.has(a.id);
    const shade = a.depth ? 1-a.depth*0.063-(a.id%4+4)%4*0.068 : 1;
    ctx.globalAlpha = alpha * (queued || active ? 1 : shade * (this.focus.size ? 0.4 : 1));
    ctx.strokeStyle = queued ? "#484b50" : color(a.color);
    ctx.setLineDash(a.id < 0 ? [3,2] : []);
    ctx.lineWidth = width;
    ctx.beginPath();
    ctx.arc(0,0,r,(a.start+gap-0.25)*turn,(a.end-gap-0.25)*turn);
    ctx.stroke();
    if (active && !queued) {
      ctx.strokeStyle = "#ffffff42";
      ctx.stroke();
    }
    ctx.globalAlpha = 1;
  }
}
