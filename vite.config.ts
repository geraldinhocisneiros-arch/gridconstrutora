import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// base './' + HashRouter: o build estático roda em qualquer hospedagem, sem regra de rewrite.
export default defineConfig({ base: './', plugins: [react()] })
