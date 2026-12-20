import { describe, expect, it } from 'vitest';
import { generateGeminiContent, parseStrictJsonObject, runGeminiAssist } from '../src/gemini';

describe('geminiAssist', () => {
  it('rejects a signed-out caller', async () => {
    await expect(runGeminiAssist(undefined, { action: 'generateCoverNote', jobTitle: 'Painter' }, {
      apiKey: 'k',
      fetchFn: (async () => new Response('{}', { status: 200 })) as typeof fetch,
    })).rejects.toThrow(/Sign in/);
  });

  it('returns the model text and does not put the key in the result', async () => {
    let seen = '';
    const fetchFn = (async (url: string) => {
      seen = url;
      return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'Ready to paint.' }] } }] }), { status: 200 });
    }) as typeof fetch;
    const result = await runGeminiAssist('u1', { action: 'generateCoverNote', jobTitle: 'Painter' }, {
      apiKey: 'DUMMY_GEMINI_KEY',
      fetchFn,
    });
    expect(result).toEqual({ text: 'Ready to paint.' });
    expect(seen).toContain('DUMMY_GEMINI_KEY');
    expect(JSON.stringify(result)).not.toContain('DUMMY_GEMINI_KEY');
  });

  it('returns a category mismatch without calling the model key back to the client', async () => {
    const fetchFn = (async () => new Response(JSON.stringify({
      candidates: [{ content: { parts: [{ text: 'MISMATCH: no' }] } }],
    }), { status: 200 })) as typeof fetch;
    const result = await runGeminiAssist('u1', {
      action: 'generateJobDescription',
      title: 'Plumber',
      categoryLabel: 'Accounting',
    }, { apiKey: 'DUMMY_GEMINI_KEY', fetchFn });
    expect(result).toMatchObject({ mismatch: true, title: 'Plumber', categoryLabel: 'Accounting' });
    expect(JSON.stringify(result)).not.toContain('DUMMY_GEMINI_KEY');
  });

  it('does not invent a passing authenticity score on the legacy assist path', async () => {
    const result = await runGeminiAssist('u1', { action: 'evaluateJobAuthenticity', job: { title: 'Fix sink' } }, {
      apiKey: 'DUMMY_GEMINI_KEY',
      fetchFn: (async () => new Response('{}', { status: 500 })) as typeof fetch,
    });
    expect(String(result.text)).toMatch(/unavailable/i);
    expect(String(result.text)).not.toContain('9/10');
  });

  it('sends multimodal inlineData through the same REST helper', async () => {
    let body: any;
    await generateGeminiContent({
      apiKey: 'DUMMY_GEMINI_KEY',
      fetchFn: (async (_url: string, init?: RequestInit) => {
        body = JSON.parse(String(init?.body ?? '{}'));
        return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: '{"riskLevel":"low"}' }] } }] }), { status: 200 });
      }) as typeof fetch,
    }, { prompt: 'kyc', images: [{ mimeType: 'image/jpeg', data: 'abc' }], json: true });
    expect(body.contents[0].parts[1].inlineData).toEqual({ mimeType: 'image/jpeg', data: 'abc' });
    expect(parseStrictJsonObject('{"riskLevel":"low"}')).toEqual({ riskLevel: 'low' });
  });
});
