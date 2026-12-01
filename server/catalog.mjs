const fields = 'product_name_nb,product_name_no,product_name_nn,product_name,product_name_en';

export function createProductCatalog({ fetchProduct = fetch } = {}) {
  const pending = new Map();
  const recent = [];

  async function lookup(code) {
    try {
      const url = new URL(`https://world.openfoodfacts.org/api/v3/product/${code}`);
      url.searchParams.set('fields', fields);
      const response = await fetchProduct(url, {
        headers: { 'User-Agent': 'Matbod/0.3.0 (https://github.com/Arildb88/Matbod_app)' },
        redirect: 'error',
        signal: AbortSignal.timeout(2500),
      });
      if (!response.ok) return null;
      const { product } = await response.json();
      for (const field of fields.split(',')) {
        const value = product?.[field];
        if (typeof value === 'string' && value.trim()) {
          return value.trim().replace(/\s+/g, ' ').slice(0, 100);
        }
      }
      return null;
    } catch {
      return null;
    }
  }

  return async function productName(code) {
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
