import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// El navegador solo habla con Vite (mismo origen) y Vite reenvía /api al backend.
// Así el celular puede abrir http://IP-DE-LA-PC:5173 sin tocar el CORS del backend.
const backend = process.env.PRESTAMOS_API ?? 'http://localhost:8080'
const proxy = { '/api': { target: backend, changeOrigin: true } }

export default defineConfig({
  plugins: [react()],
  server: { host: true, port: 5173, proxy },
  preview: { host: true, port: 5173, proxy },
})
