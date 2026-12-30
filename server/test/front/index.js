// Test only. Stands in for the app hanging up: it makes the render call, then cuts it off after ?ms=.
// The Windows runtime doesn't notice a closed socket, so a plain client abort can't test this here.
export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname !== '/cancel-after') return env.MAIN.fetch(request);
    const hangUp = new AbortController();
    const call = env.MAIN.fetch('http://inner/v1/render', {
      method: 'POST',
      headers: { 'x-kitted-device': request.headers.get('x-kitted-device') },
      body: await request.arrayBuffer(),
      signal: hangUp.signal,
    }).then((r) => r.text(), (e) => e.name);
    setTimeout(() => hangUp.abort(), Number(url.searchParams.get('ms')));
    return new Response(await call);
  },
};
