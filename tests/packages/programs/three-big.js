const T = require("three/build/three.cjs");

module.exports = function () {
  const scene = new T.Scene(), nodes = [], camera = new T.PerspectiveCamera(60, 1.6, 0.1, 500), geometry = new T.BoxGeometry(1, 1, 1), ball = new T.SphereGeometry(1, 24, 16);
  for (let i = 0; i < 40; i++) {
    let parent = new T.Group();
    scene.add(parent);
    for (let j = 0; j < 12; j++) { const mesh = new T.Mesh(j % 4 ? geometry : ball); mesh.position.set(i - 20, j * 0.4, (i * j) % 9 - 4); mesh.name = i + "/" + j; parent.add(mesh); nodes.push(mesh); if (j % 3 === 2) parent = mesh; }
  }
  const frustum = new T.Frustum(), view = new T.Matrix4(), sphere = new T.Sphere(), axis = new T.Vector3(0, 1, 0), spin = new T.Quaternion();
  let visible = 0;
  for (let frame = 0; frame < 60; frame++) {
    spin.setFromAxisAngle(axis, frame / 100);
    for (const n of nodes) { n.quaternion.multiply(spin).normalize(); n.position.applyAxisAngle(axis, 0.001); }
    camera.position.set(Math.sin(frame / 20) * 40, 10, Math.cos(frame / 20) * 40);
    camera.lookAt(0, 0, 0);
    scene.updateMatrixWorld();
    camera.updateMatrixWorld();
    frustum.setFromProjectionMatrix(view.multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse));
    scene.traverseVisible((o) => { if (o.isMesh && frustum.intersectsObject(o)) visible++; });
  }
  show("visible", visible);
  const ray = new T.Raycaster(), hits = [];
  for (let i = 0; i < 40; i++) { ray.setFromCamera(new T.Vector2((i % 8) / 4 - 0.9, i / 20 - 1), camera); hits.push(ray.intersectObject(scene, true).slice(0, 2).map((h) => h.object.name + "@" + h.distance.toFixed(3))); }
  show("rays", hits);
  const knot = new T.TorusKnotGeometry(4, 1, 200, 16);
  knot.applyMatrix4(new T.Matrix4().makeRotationX(0.3));
  knot.computeVertexNormals();
  knot.computeBoundingBox();
  show("knot", [...knot.boundingBox.min.toArray(), ...knot.attributes.normal.array.slice(900, 906)].map((x) => +x.toFixed(4)));
  const color = new T.Color();
  let mix = 0;
  for (let i = 0; i < 6000; i++) mix = (mix * 33 + color.setHSL((i % 360) / 360, 0.6, 0.4).lerp(new T.Color(i), 0.25).getHex()) % 1000003;
  show("color", mix);
};
