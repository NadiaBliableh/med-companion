// Visible clinical signs on an avatar: pallor, cyanosis, jaundice, erythema (pre-made
// textures from tools/avatar_signs/build_signs.py) and sweating (roughness lowered at run time).
// Works on any loaded avatar root (THREE.Object3D); it only swaps textures on the Head, Body
// and Eyes materials and puts the originals back when asked. See docs/AVATAR_SIGNS.md.
import * as THREE from 'three';

const manifests = new Map();   // baseUrl -> Promise<manifest>

export function loadSignsManifest(baseUrl = 'avatars/signs/') {
  if (!manifests.has(baseUrl)) {
    manifests.set(baseUrl, fetch(baseUrl + 'signs.json').then(r => {
      if (!r.ok) throw new Error('signs.json: HTTP ' + r.status);
      return r.json();
    }));
  }
  return manifests.get(baseUrl);
}

function loadImage(url) {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => resolve(img);
    img.onerror = () => reject(new Error('image failed: ' + url));
    img.src = url;
  });
}

// A new texture that samples exactly like `like` (same UV channel, wrapping, filtering).
function textureLike(image, like, colorSpace) {
  const t = image instanceof HTMLCanvasElement ? new THREE.CanvasTexture(image) : new THREE.Texture(image);
  t.flipY = false;               // glTF convention, same as the avatar's own textures
  t.colorSpace = colorSpace;
  if (like) {
    t.wrapS = like.wrapS; t.wrapT = like.wrapT;
    t.minFilter = like.minFilter; t.magFilter = like.magFilter;
    t.anisotropy = like.anisotropy; t.channel = like.channel;
    t.offset.copy(like.offset); t.repeat.copy(like.repeat); t.rotation = like.rotation;
  }
  t.needsUpdate = true;
  return t;
}

export class AvatarSigns {
  // root: the avatar's Object3D. avatarKey: the GLB file name without extension, e.g. "male_mid".
  constructor(root, avatarKey, { baseUrl = 'avatars/signs/' } = {}) {
    this.avatarKey = avatarKey;
    this.baseUrl = baseUrl;
    this.sign = null; this.level = 0; this.sweat = 0;
    this._request = 0;
    this._cache = new Map();     // url -> texture
    this._parts = {};            // part -> [{ material, map, roughnessMap, metalnessMap }]
    this._root = root;
    this._sweatTexture = null;
  }

  async _init() {
    if (this._manifest) return;
    this._manifest = await loadSignsManifest(this.baseUrl);
    const wanted = this._manifest.materials;          // { head: "Head", body: "Body", eyes: "Eyes" }
    const seen = new Set();
    this._root.traverse(o => {
      if (!o.isMesh) return;
      for (const m of (Array.isArray(o.material) ? o.material : [o.material])) {
        if (!m || seen.has(m)) continue;
        const part = Object.keys(wanted).find(p => wanted[p] === m.name);
        if (!part) continue;
        seen.add(m);
        (this._parts[part] ||= []).push({ material: m, map: m.map, roughnessMap: m.roughnessMap, metalnessMap: m.metalnessMap });
      }
    });
  }

  // sign: "pallor" | "cyanosis" | "jaundice" | "erythema" | null (normal). level: 1..3.
  async setSign(sign, level = 2) {
    await this._init();
    const request = ++this._request;
    const files = sign ? (this._manifest.avatars[this.avatarKey] || {})[sign] : null;
    if (sign && !files) throw new Error(`no "${sign}" textures for avatar "${this.avatarKey}"`);
    const textures = {};
    if (files) {
      await Promise.all(Object.entries(files).map(async ([part, pattern]) => {
        const first = (this._parts[part] || [])[0];
        if (!first) return;
        const url = this.baseUrl + pattern.replace('{level}', level);
        if (!this._cache.has(url)) this._cache.set(url, textureLike(await loadImage(url), first.map, THREE.SRGBColorSpace));
        textures[part] = this._cache.get(url);
      }));
    }
    if (request !== this._request) return;            // a newer call won
    for (const [part, entries] of Object.entries(this._parts)) {
      for (const e of entries) e.material.map = textures[part] || e.map;
    }
    this.sign = sign || null; this.level = sign ? level : 0;
  }

  // amount: 0 (dry) .. 1 (drenched). Lowers the Head roughness where masks/head_sweat.png is bright.
  async setSweat(amount) {
    await this._init();
    amount = Math.min(1, Math.max(0, Number(amount) || 0));
    const head = this._parts.head || [];
    this.sweat = amount;
    if (!head.length || !head[0].roughnessMap) return;
    if (amount === 0) {
      for (const e of head) { e.material.roughnessMap = e.roughnessMap; e.material.metalnessMap = e.metalnessMap; }
      return;
    }
    if (!this._sweatSource) {
      const src = head[0].roughnessMap.image;
      const w = src.width, h = src.height;
      const mask = await loadImage(this.baseUrl + this._manifest.sweat_mask);
      const read = (image) => {
        const c = document.createElement('canvas'); c.width = w; c.height = h;
        const ctx = c.getContext('2d', { willReadFrequently: true });
        ctx.drawImage(image, 0, 0, w, h);
        return ctx.getImageData(0, 0, w, h);
      };
      const canvas = document.createElement('canvas'); canvas.width = w; canvas.height = h;
      this._sweatSource = { base: read(src), mask: read(mask).data, canvas, ctx: canvas.getContext('2d') };
    }
    if (amount !== this.sweat) return;                // a newer call won while the mask loaded
    const { base, mask, canvas, ctx } = this._sweatSource;
    const out = new ImageData(new Uint8ClampedArray(base.data), base.width, base.height);
    for (let i = 0; i < out.data.length; i += 4) {    // glTF: roughness lives in the green channel
      out.data[i + 1] = base.data[i + 1] * (1 - 0.88 * amount * (mask[i] / 255));
    }
    ctx.putImageData(out, 0, 0);
    if (!this._sweatTexture) this._sweatTexture = textureLike(canvas, head[0].roughnessMap, THREE.NoColorSpace);
    this._sweatTexture.needsUpdate = true;
    for (const e of head) { e.material.roughnessMap = this._sweatTexture; e.material.metalnessMap = this._sweatTexture; }
  }

  // Put the avatar's own textures back and free the ones made here.
  dispose() {
    this._request++;
    for (const entries of Object.values(this._parts)) {
      for (const e of entries) { e.material.map = e.map; e.material.roughnessMap = e.roughnessMap; e.material.metalnessMap = e.metalnessMap; }
    }
    for (const t of this._cache.values()) t.dispose();
    this._cache.clear();
    if (this._sweatTexture) { this._sweatTexture.dispose(); this._sweatTexture = null; }
    this._sweatSource = null;
    this.sign = null; this.level = 0; this.sweat = 0;
  }
}
