const nameFields = ['product_name_nb', 'product_name_no', 'product_name_nn', 'product_name', 'product_name_en'];
const fields = [...nameFields, 'image_front_small_url'].join(',');

function imageUrl(value) {
  try {
    const url = new URL(value);
    if (url.protocol === 'https:' && !url.username && !url.password &&
        ['images.openfoodfacts.org', 'static.openfoodfacts.org'].includes(url.host)) return url.href;
  } catch {
    // The catalog may list products without an image.
  }
  return null;
}

export function createProductCatalog({ fetchProduct = fetch } = {}) {
  const pending = new Map();
  const recent = [];

  async function lookup(code) {
    try {
      const url = new URL(`https://world.openfoodfacts.org/api/v2/product/${code}`);
      url.searchParams.set('fields', fields);
      const response = await fetchProduct(url, {
        headers: { 'User-Agent': 'Matbod/0.3.0 (https://github.com/Arildb88/Matbod_app)' },
        redirect: 'error',
        signal: AbortSignal.timeout(2500),
      });
      if (!response.ok) return null;
      const { product } = await response.json();
      const name = nameFields.map((field) => product?.[field])
        .find((value) => typeof value === 'string' && value.trim());
      return {
        name: name?.trim().replace(/\s+/g, ' ').slice(0, 100) ?? null,
        imageUrl: imageUrl(product?.image_front_small_url),
      };
    } catch {
      return null;
    }
  }

  return async function productInfo(code) {
    if (!/^(?:\d{8}|\d{13,14})$/.test(code)) return null;
    if (pending.has(code)) return pending.get(code);
    const now = Date.now();
    while (recent[0] <= now - 60_000) recent.shift();
    if (pending.size >= 4 || recent.length >= 60) return null;
    recent.push(now);
    const request = lookup(code).finally(() => pending.delete(code));
    pending.set(code, request);
    return request;
  };
}
