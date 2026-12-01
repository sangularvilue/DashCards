import { render } from 'preact';
import { useEffect, useState } from 'preact/hooks';
import './styles.css';
import { Landing } from './ui/Landing';
import { CameraPage } from './ui/CameraPage';
import { ProjectorPage } from './ui/ProjectorPage';
import { PrintPage } from './ui/PrintPage';
import { TeacherApp } from './ui/teacher/TeacherApp';

export function parseHash(): { path: string; params: URLSearchParams } {
  const h = location.hash.replace(/^#/, '') || '/';
  const [path, query = ''] = h.split('?');
  return { path, params: new URLSearchParams(query) };
}

function App() {
  const [route, setRoute] = useState(parseHash());
  useEffect(() => {
    const f = () => setRoute(parseHash());
    window.addEventListener('hashchange', f);
    return () => window.removeEventListener('hashchange', f);
  }, []);
  switch (route.path) {
    case '/camera':
      return <CameraPage params={route.params} />;
    case '/projector':
      return <ProjectorPage />;
    case '/print':
      return <PrintPage params={route.params} />;
    case '/teacher':
      return <TeacherApp />;
    default:
      return <Landing />;
  }
}

render(<App />, document.getElementById('app')!);
