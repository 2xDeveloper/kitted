// A stand-in for Google's API. It records each call and answers in Google's shapes, handing the photo back as the "edit".
// In tests, set fake.answer to change how it replies. To run it alone for the app: node test/fake-google.mjs 8788
import { createServer } from 'node:http';
import { pathToFileURL } from 'node:url';

export function imageReply(path, json) {
  const data = json.input?.find((part) => part.type === 'image')?.data ??
    json.contents?.[0]?.parts?.find((part) => part.inlineData)?.inlineData.data;
  if (path.endsWith('/interactions')) {
    return { status: 'completed', steps: [{ type: 'model_output', content: [{ type: 'image', mime_type: 'image/jpeg', data }] }] };
  }
  return { candidates: [{ content: { parts: [{ inlineData: { mimeType: 'image/jpeg', data } }], role: 'model' }, finishReason: 'STOP' }] };
}

export function textReply(json) {
  const user = json.contents?.[0]?.parts?.find((part) => part.text)?.text ?? '';
  const answer = user.includes('JSON fields:') ? { unknown: true } : { reply: 'On it.', edit: { instruction: user, title: 'Test build', scope: 'car' }, suggestions: [] };
  return { candidates: [{ content: { parts: [{ text: JSON.stringify(answer) }], role: 'model' }, finishReason: 'STOP' }] };
}

const isTextModel = (path) => path.includes('flash-lite');

/** The normal answer: success in the right shape. */
export function success(path, json) {
  return { status: 200, body: isTextModel(path) ? textReply(json) : imageReply(path, json) };
}

export function startFakeGoogle(port = 0) {
  const fake = { calls: [], answer: success, port: 0, url: '', cutOff: 0 };
  const server = createServer((request, response) => {
    const chunks = [];
    request.on('data', (chunk) => chunks.push(chunk));
    request.on('end', () => {
      let json = null;
      try {
        json = JSON.parse(Buffer.concat(chunks).toString());
      } catch {}
      fake.calls.push({ path: request.url, json, key: request.headers['x-goog-api-key'], revision: request.headers['api-revision'], encoding: request.headers['accept-encoding'] });
      const answer = fake.answer(request.url, json);
      if (answer === 'hang up') return request.socket.destroy();
      if (answer === 'hold') {
        // Never answers, like a render still running. Counts when the caller gives up on it.
        response.on('close', () => {
          fake.cutOff += 1;
        });
        return;
      }
      response.writeHead(answer.status, { 'content-type': 'application/json' });
      response.end(JSON.stringify(answer.body));
    });
  });
  return new Promise((resolve) => {
    server.listen(port, '127.0.0.1', () => {
      fake.port = server.address().port;
      fake.url = `http://127.0.0.1:${fake.port}/v1beta`;
      fake.close = () => new Promise((done) => {
        server.closeAllConnections();
        server.close(done);
      });
      resolve(fake);
    });
  });
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const fake = await startFakeGoogle(Number(process.argv[2] ?? 8788));
  console.log(`fake Google on ${fake.url}`);
}
