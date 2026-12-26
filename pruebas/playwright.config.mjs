import { defineConfig, devices } from '@playwright/test';
import { existsSync } from 'node:fs';

const CHROMIUM = '/opt/pw-browsers/chromium';   // el que ya viene instalado en los entornos de Claude
const chromium = { launchOptions: { args: ['--host-resolver-rules=MAP dtc-pruebas-local.supabase.co 127.0.0.1', '--no-proxy-server'], ...(existsSync(CHROMIUM) ? { executablePath: CHROMIUM } : {}) } };
const webkit = { connectOptions: { wsEndpoint: 'ws://127.0.0.1:54335/' } };   // motor de Safari, en Docker (compose.yml)

export default defineConfig({
  testDir: 'e2e', outputDir: '.local/resultados', globalSetup: './e2e/preparar.mjs',
  timeout: 60_000, expect: { timeout: 10_000 }, workers: 4, fullyParallel: true, retries: 0,
  reporter: [['list'], ['html', { open: 'never', outputFolder: '.local/informe' }]],
  use: { baseURL: 'http://localhost:3000', locale: 'es-ES', timezoneId: 'Europe/Madrid', serviceWorkers: 'block', ignoreHTTPSErrors: true, screenshot: 'only-on-failure' },
  testIgnore: 'ia.spec.mjs',
  // «ia» enciende la IA para toda la base de pruebas: nunca a la vez que los demás (npm run ia).
  projects: process.env.IA ? [{ name: 'ia', testIgnore: [], testMatch: 'ia.spec.mjs', use: { ...devices['Pixel 7'], ...chromium } }] : [
    { name: 'chrome', use: { ...devices['Desktop Chrome'], ...chromium } },
    { name: 'android', use: { ...devices['Pixel 7'], ...chromium } },
    { name: 'safari', use: { ...devices['Desktop Safari'], ...webkit } },
    { name: 'iphone', use: { ...devices['iPhone 15'], ...webkit } }
  ]
});
