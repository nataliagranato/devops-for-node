const request = require('supertest');
const app = require('../src/app');

describe('GET /status', () => {
  it('returns 200 with expected shape', async () => {
    const res = await request(app).get('/status');
    expect(res.status).toBe(200);
    expect(res.body).toMatchObject({
      status: 'ok',
      environment: expect.any(String),
      version: expect.any(String),
      uptime: expect.any(Number),
      timestamp: expect.any(String),
    });
  });

  it('timestamp is a valid ISO 8601 string', async () => {
    const res = await request(app).get('/status');
    expect(() => new Date(res.body.timestamp).toISOString()).not.toThrow();
  });

  it('uptime is a positive number', async () => {
    const res = await request(app).get('/status');
    expect(res.body.uptime).toBeGreaterThan(0);
  });
});

describe('GET /health', () => {
  it('returns 200 with healthy: true', async () => {
    const res = await request(app).get('/health');
    expect(res.status).toBe(200);
    expect(res.body).toEqual({ healthy: true });
  });
});

describe('Unknown routes', () => {
  it('returns 404 for unknown path', async () => {
    const res = await request(app).get('/unknown');
    expect(res.status).toBe(404);
    expect(res.body).toHaveProperty('error', 'Not found');
  });
});

describe('Security headers', () => {
  it('includes X-Content-Type-Options header (helmet)', async () => {
    const res = await request(app).get('/status');
    expect(res.headers['x-content-type-options']).toBe('nosniff');
  });
});
