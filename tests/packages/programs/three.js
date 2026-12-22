const T = require("three/build/three.cjs");

module.exports = function () {
  const f = (a) => Array.from(a, (x) => +x.toFixed(5));
  const scene = new T.Scene(), group = new T.Group();
  scene.add(group);
  for (let i = 0; i < 60; i++) {
    const g = i % 3 ? new T.BoxGeometry(1, 2, 3, 2, 2, 2) : new T.SphereGeometry(1, 16, 12);
    const mesh = new T.Mesh(g, new T.MeshBasicMaterial({ color: i * 4321 }));
    mesh.position.set(Math.sin(i) * 10, i / 5, Math.cos(i) * 10);
    mesh.rotation.set(i / 10, i / 7, 0, "ZYX");
    mesh.scale.setScalar(1 + i / 60);
    mesh.name = "m" + i;
    (i % 2 ? group : scene).add(mesh);
  }
  group.rotateY(0.5);
  scene.updateMatrixWorld(true);
  show("world", f(scene.getObjectByName("m17").matrixWorld.elements));
  const camera = new T.PerspectiveCamera(50, 1.5, 0.1, 100);
  camera.position.set(0, 5, 40);
  camera.lookAt(0, 0, 0);
  camera.updateMatrixWorld();
  show("project", f(new T.Vector3(1, 2, 3).project(camera).toArray()));
  const ray = new T.Raycaster();
  let hits = [];
  for (let i = 0; i < 80; i++) { ray.setFromCamera(new T.Vector2(i / 40 - 1, (i % 9) / 9 - 0.4), camera); hits.push(ray.intersectObjects(scene.children, true).map((h) => h.object.name + "@" + h.distance.toFixed(3))); }
  show("rays", hits);
  const box = new T.Box3().setFromObject(scene);
  show("bounds", [f(box.min.toArray()), f(box.max.toArray())]);
  show("frustum", new T.Frustum().setFromProjectionMatrix(new T.Matrix4().multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse)).containsPoint(new T.Vector3()));
  const knot = new T.TorusKnotGeometry(3, 1, 80, 10);
  knot.computeBoundingSphere();
  knot.computeVertexNormals();
  show("knot", [knot.attributes.position.count, +knot.boundingSphere.radius.toFixed(4), f(knot.attributes.normal.array.slice(300, 306))]);
  const q = new T.Quaternion().setFromEuler(new T.Euler(0.1, 0.2, 0.3)).slerp(new T.Quaternion(0, 1, 0, 0), 0.3);
  show("quaternion", f(q.toArray()));
  const shape = new T.Shape().moveTo(0, 0).lineTo(4, 0).bezierCurveTo(5, 2, 3, 4, 0, 4).closePath();
  shape.holes.push(new T.Path().absarc(1.5, 1.5, 0.5, 0, Math.PI * 2, true));
  const extruded = new T.ExtrudeGeometry(shape, { depth: 1, bevelEnabled: true, bevelSegments: 2 });
  show("extrude", [extruded.attributes.position.count, +T.ShapeUtils.area(shape.getPoints(12)).toFixed(5)]);
  show("curve", f(new T.CatmullRomCurve3([new T.Vector3(0, 0, 0), new T.Vector3(1, 3, 0), new T.Vector3(4, 0, 2)]).getSpacedPoints(6).flatMap((p) => p.toArray())));
  show("color", [new T.Color("hsl(200, 50%, 40%)").getHexString(), new T.Color("tomato").offsetHSL(0.1, 0, 0).getStyle()]);
  const mixer = new T.AnimationMixer(group);
  mixer.clipAction(new T.AnimationClip("c", 2, [new T.VectorKeyframeTrack(".position", [0, 1, 2], [0, 0, 0, 5, 1, 0, 0, 0, 9])])).play();
  for (let i = 0; i < 90; i++) mixer.update(1 / 60);
  show("animation", f(group.position.toArray()));
  scene.traverse((o) => { o.uuid = o.name; if (o.geometry) o.geometry.uuid = "g" + o.name; if (o.material) o.material.uuid = "x" + o.name; });
  show("json", JSON.stringify(scene.toJSON()).length > 1000);
};
