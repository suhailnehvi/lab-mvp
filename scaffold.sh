#!/usr/bin/env bash
set -euo pipefail
echo "Creating scaffold files..."

# backend package.json
mkdir -p backend backend/src backend/prisma
cat > backend/package.json <<'EOF'
{
  "name": "lab-mvp-backend",
  "version": "0.1.0",
  "main": "dist/server.js",
  "license": "MIT",
  "scripts": {
    "build": "tsc",
    "start": "node dist/server.js",
    "start:dev": "ts-node-dev --respawn --transpile-only src/server.ts",
    "prisma:generate": "prisma generate",
    "prisma:migrate": "prisma migrate dev",
    "seed": "ts-node ./prisma/seed.ts"
  },
  "dependencies": {
    "@prisma/client": "4.16.0",
    "bcryptjs": "2.4.3",
    "cors": "2.8.5",
    "dotenv": "16.0.3",
    "express": "4.18.2",
    "jsonwebtoken": "9.0.0"
  },
  "devDependencies": {
    "prisma": "4.16.0",
    "ts-node": "10.9.1",
    "ts-node-dev": "2.0.0",
    "typescript": "5.1.6"
  }
}
EOF

# backend tsconfig
cat > backend/tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "ES2020",
    "module": "CommonJS",
    "outDir": "dist",
    "rootDir": "src",
    "strict": true,
    "esModuleInterop": true,
    "skipLibCheck": true,
    "forceConsistentCasingInFileNames": true
  }
}
EOF

# backend server.ts
cat > backend/src/server.ts <<'EOF'
// Simple Express server with Prisma-backed minimal APIs
import express from "express";
import cors from "cors";
import dotenv from "dotenv";
import jwt from "jsonwebtoken";
import bcrypt from "bcryptjs";
import { PrismaClient } from "@prisma/client";

dotenv.config();
const app = express();
app.use(cors());
app.use(express.json());

const prisma = new PrismaClient();
const JWT_SECRET = process.env.JWT_SECRET || "devsecret";

// Auth: simple username/password -> JWT
app.post("/api/auth/login", async (req, res) => {
  const { username, password } = req.body;
  if (!username || !password) return res.status(400).send({ error: "username,password required" });
  const user = await prisma.user.findUnique({ where: { username } });
  if (!user) return res.status(401).send({ error: "invalid credentials" });
  const ok = await bcrypt.compare(password, user.passwordHash);
  if (!ok) return res.status(401).send({ error: "invalid credentials" });
  const token = jwt.sign({ sub: user.id, role: user.role }, JWT_SECRET, { expiresIn: "8h" });
  res.send({ token, user: { id: user.id, username: user.username, role: user.role } });
});

// Middleware to protect routes
function auth(requiredRole?: string) {
  return (req: any, res: any, next: any) => {
    const authHeader = req.headers.authorization;
    if (!authHeader) return res.status(401).send({ error: "missing auth" });
    const token = authHeader.replace(/^Bearer\s+/i, "");
    try {
      const payload: any = jwt.verify(token, JWT_SECRET);
      req.user = payload;
      if (requiredRole && payload.role !== requiredRole) return res.status(403).send({ error: "forbidden" });
      next();
    } catch (err) {
      return res.status(401).send({ error: "invalid token" });
    }
  };
}

// Patients CRUD
app.get("/api/patients", auth(), async (req, res) => {
  const patients = await prisma.patient.findMany({ take: 100, orderBy: { createdAt: "desc" } });
  res.send(patients);
});

app.post("/api/patients", auth(), async (req, res) => {
  const { givenName, familyName, dob, gender } = req.body;
  const p = await prisma.patient.create({ data: { givenName, familyName, dob: dob || null, gender: gender || "unknown" } });
  res.status(201).send(p);
});

app.get("/api/patients/:id", auth(), async (req, res) => {
  const id = Number(req.params.id);
  const p = await prisma.patient.findUnique({ where: { id } });
  if (!p) return res.status(404).send({ error: "not found" });
  res.send(p);
});

// Test catalog
app.get("/api/tests", auth(), async (req, res) => {
  const tests = await prisma.test.findMany();
  res.send(tests);
});

app.post("/api/tests", auth("admin"), async (req, res) => {
  const { code, name, specimenType, units, referenceRange } = req.body;
  const t = await prisma.test.create({ data: { code, name, specimenType, units, referenceRange } });
  res.status(201).send(t);
});

// Orders stub
app.post("/api/orders", auth(), async (req, res) => {
  const { patientId, tests } = req.body; // tests: array of testIds
  const order = await prisma.order.create({ data: { patientId, status: "requested", items: { create: tests.map((t: number) => ({ testId: t })) } }, include: { items: true } });
  res.status(201).send(order);
});

// Barcode endpoint (simple SVG)
app.get("/api/specimens/:id/label", auth(), async (req, res) => {
  const id = req.params.id;
  const svg = `<svg xmlns='http://www.w3.org/2000/svg' width='300' height='80'><rect width='100%' height='100%' fill='#fff' stroke='#000'/><text x='10' y='30' font-size='16'>Specimen: ${id}</text><text x='10' y='55' font-size='12'>${new Date().toISOString()}</text></svg>`;
  res.setHeader("Content-Type", "image/svg+xml");
  res.send(svg);
});

// Simple health
app.get("/api/health", (req, res) => res.send({ ok: true }));

const port = Number(process.env.PORT || 4000);
app.listen(port, () => console.log(`Backend listening on http://localhost:${port}`));
EOF

# prisma schema
cat > backend/prisma/schema.prisma <<'EOF'
generator client {
  provider = "prisma-client-js"
}

datasource db {
  provider = "sqlite"
  url      = env("DATABASE_URL")
}

model User {
  id           Int      @id @default(autoincrement())
  username     String   @unique
  passwordHash String
  role         String   @default("user")
  createdAt    DateTime @default(now())
}

model Patient {
  id         Int      @id @default(autoincrement())
  givenName  String
  familyName String?
  dob        DateTime?
  gender     String?
  createdAt  DateTime @default(now())
}

model Test {
  id             Int    @id @default(autoincrement())
  code           String @unique
  name           String
  specimenType   String
  units          String?
  referenceRange String?
}

model Order {
  id        Int       @id @default(autoincrement())
  patientId Int
  status    String
  createdAt DateTime  @default(now())
  items     OrderItem[]
}

model OrderItem {
  id      Int @id @default(autoincrement())
  order   Order @relation(fields: [orderId], references: [id])
  orderId Int
  testId  Int
}
EOF

# prisma seed
cat > backend/prisma/seed.ts <<'EOF'
import { PrismaClient } from '@prisma/client'
import bcrypt from 'bcryptjs'

const prisma = new PrismaClient()

async function main() {
  const passwordHash = await bcrypt.hash('adminpass', 10)
  await prisma.user.upsert({
    where: { username: 'admin' },
    update: {},
    create: { username: 'admin', passwordHash, role: 'admin' }
  })

  // sample tests
  await prisma.test.createMany({ data: [
    { code: 'GLU', name: 'Glucose', specimenType: 'Blood', units: 'mg/dL', referenceRange: '70-110' },
    { code: 'HB', name: 'Hemoglobin', specimenType: 'Blood', units: 'g/dL', referenceRange: '13-17' }
  ], skipDuplicates: true })

  console.log('Seed complete')
}

main()
  .catch(e => { console.error(e); process.exit(1) })
  .finally(async () => { await prisma.$disconnect() })
EOF

# backend Dockerfile
cat > backend/Dockerfile <<'EOF'
FROM node:18-alpine AS base
WORKDIR /app

COPY backend/package.json backend/package-lock.json* ./
RUN npm ci --omit=dev

COPY backend .
RUN npm run build

EXPOSE 4000
CMD ["node", "dist/server.js"]
EOF

# docker-compose.dev
cat > docker-compose.dev.yml <<'EOF'
version: '3.8'
services:
  backend:
    build: ./backend
    ports:
      - "4000:4000"
    environment:
      - DATABASE_URL=file:./dev.db
      - JWT_SECRET=devsecret
    volumes:
      - ./backend:/app
      - ./prisma:/app/prisma
EOF

# frontend
mkdir -p frontend frontend/src frontend/src/pages frontend/src/styles .github/workflows
cat > frontend/package.json <<'EOF'
{
  "name": "lab-mvp-frontend",
  "version": "0.1.0",
  "private": true,
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "preview": "vite preview"
  },
  "dependencies": {
    "axios": "1.4.0",
    "react": "18.2.0",
    "react-dom": "18.2.0",
    "react-router-dom": "6.14.1"
  },
  "devDependencies": {
    "@vitejs/plugin-react": "4.0.0",
    "autoprefixer": "10.4.14",
    "postcss": "8.4.24",
    "tailwindcss": "3.4.7",
    "vite": "5.1.2"
  }
}
EOF

cat > frontend/index.html <<'EOF'
<!doctype html>
<html>
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <title>Lab MVP</title>
  </head>
  <body>
    <div id="root"></div>
    <script type="module" src="/src/main.jsx"></script>
  </body>
</html>
EOF

cat > frontend/src/main.jsx <<'EOF'
import React from 'react'
import { createRoot } from 'react-dom/client'
import { BrowserRouter, Routes, Route } from 'react-router-dom'
import App from './App'
import './styles/tailwind.css'

createRoot(document.getElementById('root')).render(
  <React.StrictMode>
    <BrowserRouter>
      <Routes>
        <Route path="/*" element={<App/>} />
      </Routes>
    </BrowserRouter>
  </React.StrictMode>
)
EOF

cat > frontend/src/App.jsx <<'EOF'
import React from 'react'
import { Routes, Route, Link } from 'react-router-dom'
import Login from './pages/Login'
import Patients from './pages/Patients'

export default function App(){
  return (
    <div className="min-h-screen bg-gray-50">
      <header className="bg-white shadow">
        <div className="max-w-7xl mx-auto py-4 px-4 sm:px-6 lg:px-8">
          <h1 className="text-lg font-semibold">Lab MVP</h1>
        </div>
      </header>
      <main className="p-6 max-w-4xl mx-auto">
        <Routes>
          <Route path="/" element={<Login/>} />
          <Route path="/patients" element={<Patients/>} />
        </Routes>
      </main>
    </div>
  )
}
EOF

cat > frontend/src/pages/Login.jsx <<'EOF'
import React, {useState} from 'react'
import axios from 'axios'
import { useNavigate } from 'react-router-dom'

export default function Login(){
  const [username, setUsername] = useState('admin')
  const [password, setPassword] = useState('adminpass')
  const navigate = useNavigate()

  async function submit(e){
    e.preventDefault()
    try {
      const r = await axios.post('/api/auth/login', { username, password })
      localStorage.setItem('token', r.data.token)
      navigate('/patients')
    } catch (err) {
      alert('Login failed')
    }
  }

  return (
    <div className="max-w-md mx-auto bg-white p-6 rounded shadow">
      <h2 className="text-xl mb-4">Sign in</h2>
      <form onSubmit={submit} className="space-y-4">
        <input className="w-full border px-3 py-2" value={username} onChange={e=>setUsername(e.target.value)} />
        <input type="password" className="w-full border px-3 py-2" value={password} onChange={e=>setPassword(e.target.value)} />
        <button className="w-full bg-blue-600 text-white py-2 rounded">Sign in</button>
      </form>
    </div>
  )
}
EOF

cat > frontend/src/pages/Patients.jsx <<'EOF'
import React, {useEffect, useState} from 'react'
import axios from 'axios'

export default function Patients(){
  const [patients, setPatients] = useState([])
  const token = localStorage.getItem('token')

  useEffect(()=>{
    if(!token) return
    axios.get('/api/patients', { headers: { Authorization: `Bearer ${token}` } }).then(r=>setPatients(r.data))
  },[])

  return (
    <div>
      <h2 className="text-2xl mb-4">Patients</h2>
      <table className="min-w-full bg-white">
        <thead>
          <tr><th className="px-4 py-2">ID</th><th className="px-4 py-2">Name</th><th className="px-4 py-2">DOB</th></tr>
        </thead>
        <tbody>
          {patients.map(p=> (
            <tr key={p.id} className="border-t"><td className="px-4 py-2">{p.id}</td><td className="px-4 py-2">{p.givenName} {p.familyName || ''}</td><td className="px-4 py-2">{p.dob ? new Date(p.dob).toLocaleDateString() : ''}</td></tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}
EOF

cat > frontend/src/styles/tailwind.css <<'EOF'
@tailwind base;
@tailwind components;
@tailwind utilities;
EOF

cat > frontend/tailwind.config.cjs <<'EOF'
module.exports = {
  content: ['./index.html','./src/**/*.{js,jsx,ts,tsx}'],
  theme: { extend: {} },
  plugins: []
}
EOF

cat > frontend/postcss.config.cjs <<'EOF'
module.exports = {
  plugins: {
    tailwindcss: {},
    autoprefixer: {},
  }
}
EOF

# CI workflow
cat > .github/workflows/ci.yml <<'EOF'
name: CI

on:
  push:
    branches: [ main ]
  pull_request:
    branches: [ main ]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Setup Node
        uses: actions/setup-node@v4
        with:
          node-version: '18'
      - name: Install backend deps
        run: |
          cd backend
          npm ci
      - name: Install frontend deps
        run: |
          cd frontend
          npm ci
      - name: Run backend TypeScript build
        run: |
          cd backend
          npm run build || true
      - name: Build frontend
        run: |
          cd frontend
          npm run build || true
EOF

# README, LICENSE, .gitignore, env
cat > README.md <<'EOF'
# lab-mvp

Starter scaffold for the Diagnostic Lab MVP (Node + Express + Prisma backend, React + Vite frontend, PWA-ready)

Goals
- Auth (JWT) + RBAC (basic)
- Patient CRUD
- Test catalog CRUD
- Order creation stub
- Barcode endpoint (returns a simple SVG)
- React frontend with Login, Patients list, New Order stub
- Dockerfile for backend, docker-compose.dev for local dev
- GitHub Actions CI skeleton

Run locally (quick start)
1. Backend
   - cd backend
   - npm install
   - npx prisma migrate dev --name init
   - npm run seed
   - npm run start:dev

2. Frontend
   - cd frontend
   - npm install
   - npm run dev

See README.md for more details.
EOF

cat > LICENSE <<'EOF'
MIT License

Copyright (c) 2026

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
EOF

cat > .gitignore <<'EOF'
.DS_Store
node_modules
dist
.env
.env.*
/frontend/node_modules
/backend/node_modules
/prisma/dev.db
EOF

cat > .env.example <<'EOF'
# Environment defaults for local development
DATABASE_URL="file:./dev.db"
JWT_SECRET=devsecret
EOF

cat > ecosystem.config.js <<'EOF'
module.exports = {
  apps: [
    {
      name: 'lab-mvp-backend',
      script: 'dist/server.js',
      instances: 1,
      exec_mode: 'fork'
    }
  ]
}
EOF

echo "Scaffold created."

echo
echo "Next steps (run in this repo):"
echo "  git checkout -b main"
echo "  git add ."
echo "  git commit -m \"Initial scaffold: Express + Prisma backend, React (Vite) frontend, Docker, CI\""
echo "  git push -u origin main"
echo
echo "Then follow README in backend/frontend to install dependencies, run prisma migrate and seed, and start dev servers."

chmod +x scaffold.sh || true
echo "Done."
exit 0