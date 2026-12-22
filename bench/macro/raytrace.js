class Vec {
  constructor(x, y, z) {
    this.x = x;
    this.y = y;
    this.z = z;
  }
  plus(o) {
    return new Vec(this.x + o.x, this.y + o.y, this.z + o.z);
  }
  minus(o) {
    return new Vec(this.x - o.x, this.y - o.y, this.z - o.z);
  }
  times(k) {
    return new Vec(this.x * k, this.y * k, this.z * k);
  }
  dot(o) {
    return this.x * o.x + this.y * o.y + this.z * o.z;
  }
  unit() {
    return this.times(1 / Math.sqrt(this.dot(this)));
  }
}

class Ray {
  constructor(origin, direction) {
    this.origin = origin;
    this.direction = direction;
  }
  at(t) {
    return this.origin.plus(this.direction.times(t));
  }
}

class Sphere {
  constructor(center, radius, color, mirror) {
    this.center = center;
    this.radius = radius;
    this.color = color;
    this.mirror = mirror;
  }
  hit(ray) {
    const l = this.center.minus(ray.origin);
    const b = l.dot(ray.direction);
    const d = b * b - l.dot(l) + this.radius * this.radius;
    if (d < 0) return Infinity;
    const root = Math.sqrt(d);
    if (b - root > 1e-4) return b - root;
    return b + root > 1e-4 ? b + root : Infinity;
  }
  normal(p) {
    return p.minus(this.center).unit();
  }
  shade() {
    return this.color;
  }
}

class Floor {
  constructor(y, mirror) {
    this.y = y;
    this.mirror = mirror;
    this.up = new Vec(0, 1, 0);
    this.dark = new Vec(0.1, 0.1, 0.1);
    this.light = new Vec(0.9, 0.9, 0.9);
  }
  hit(ray) {
    if (Math.abs(ray.direction.y) < 1e-6) return Infinity;
    const t = (this.y - ray.origin.y) / ray.direction.y;
    return t > 1e-4 ? t : Infinity;
  }
  normal() {
    return this.up;
  }
  shade(p) {
    return ((Math.floor(p.x) + Math.floor(p.z)) & 1) === 0 ? this.dark : this.light;
  }
}

class Scene {
  constructor(objects, lights) {
    this.objects = objects;
    this.lights = lights;
    this.background = new Vec(0.2, 0.3, 0.5);
  }
  nearest(ray) {
    let best = null, distance = Infinity;
    for (const object of this.objects) {
      const t = object.hit(ray);
      if (t < distance) {
        distance = t;
        best = object;
      }
    }
    return { object: best, distance };
  }
  trace(ray, depth) {
    const { object, distance } = this.nearest(ray);
    if (object === null) return this.background;
    const p = ray.at(distance);
    const n = object.normal(p);
    const base = object.shade(p);
    let color = base.times(0.15);
    for (const light of this.lights) {
      const to = light.minus(p);
      const reach = Math.sqrt(to.dot(to));
      const direction = to.times(1 / reach);
      const facing = n.dot(direction);
      if (facing <= 0) continue;
      if (this.nearest(new Ray(p, direction)).distance < reach) continue;
      color = color.plus(base.times(facing * 0.6));
    }
    if (object.mirror > 0 && depth > 0) {
      const d = ray.direction;
      const reflected = new Ray(p, d.minus(n.times(2 * d.dot(n))));
      color = color.times(1 - object.mirror).plus(this.trace(reflected, depth - 1).times(object.mirror));
    }
    return color;
  }
}

function main() {
  const scene = new Scene(
    [
      new Floor(-1, 0.2),
      new Sphere(new Vec(0, 0, 5), 1, new Vec(0.9, 0.2, 0.2), 0.3),
      new Sphere(new Vec(2, 0.5, 6), 1.5, new Vec(0.2, 0.9, 0.3), 0.4),
      new Sphere(new Vec(-2, 0, 4), 0.8, new Vec(0.2, 0.3, 0.9), 0.1),
    ],
    [new Vec(-5, 6, 0), new Vec(4, 8, 1)],
  );
  const size = 145;
  const eye = new Vec(0, 0.5, -2);
  let sum = 0;
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const direction = new Vec((x - size / 2) / size, (size / 2 - y) / size, 1).unit();
      const c = scene.trace(new Ray(eye, direction), 3);
      sum += Math.floor(Math.min(1, c.x) * 255) + Math.floor(Math.min(1, c.y) * 255) + Math.floor(Math.min(1, c.z) * 255);
    }
  }
  return sum;
}

const expected = 5851741;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
