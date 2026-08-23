import heapq


def dijkstra(graph, start):
    """
    Algorytm Dijkstry do znajdzenia najkrótszych ścieżek od węzła startowego.
    
    Args:
        graph: Słownik w grafie bezwzględnym, gdzie graph[u] = [v, w] oznacza
               krawędź z u do v o wadze w
        start: Węzeł startowy
    
    Returns:
        distances: Słownik z odleglościami od startu do wszystkich innych węzłów
        previous: Słownik z poprzednikami dla rekonstrukcji ścieżek
    """
    # Inicjalizacja odległości - infinity dla wszystkich, 0 dla startu
    distances = {node: float('infinity') for node in graph}
    distances[start] = 0
    
    # Tablica do śledzenia poprzedników
    previous = {node: None for node in graph}
    
    # Priorytetowa kolejka (min-heap): przechowuje pary (odleglosc, węzeł)
    pq = [(0, start)]
    visited = set()
    
    while pq:
        current_dist, current_node = heapq.heappop(pq)
        
        # Pomijamy już odwiedzone węzły
        if current_node in visited:
            continue
        
        visited.add(current_node)
        
        # Przechodzimy przez wszystkie sąsiadów
        for neighbor, weight in graph[current_node]:
            distance = current_dist + weight
            
            # Jeśli znaleziono krótszą ścieżkę do sąsiada
            if distance < distances[neighbor]:
                distances[neighbor] = distance
                previous[neighbor] = current_node
                heapq.heappush(pq, (distance, neighbor))
    
    return distances, previous


def reconstruct_path(previous, start, end):
    """
    Rekonstruuje najkrótszą ścieżkę od startu do końca.
    
    Args:
        previous: Słownik z poprzednikami zwracany przez dijkstra()
        start: Węzeł startowy
        end: Węzeł końcowy
    
    Returns:
        Lista węzłów tworzących ścieżkę (od startu do końca)
    """
    path = []
    current = end
    
    while current is not None:
        path.append(current)
        current = previous[current]
    
    path.reverse()
    return path


if __name__ == "__main__":
    # Przykład użycia
    graph = {
        'A': [('B', 1), ('C', 4)],
        'B': [('A', 1), ('C', 2), ('D', 5)],
        'C': [('A', 4), ('B', 2), ('D', 1)],
        'D': [('B', 5), ('C', 1)]
    }
    
    distances, previous = dijkstra(graph, 'A')
    print("Odległości od węzła A:")
    for node, dist in distances.items():
        print(f"  A -> {node}: {dist}")
    
    path = reconstruct_path(previous, 'A', 'D')
    print(f"\nNajkrótsza ścieżka z A do D: {' -> '.join(path)}")
